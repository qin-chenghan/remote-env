// Optimized NZ x86 kernel (A+B):
//  A: E8M0 scale (power of two) is applied to the fp32 dot product once per
//     row and group instead of converting every weight to fp32, scaling and
//     rounding to bf16.  Weight*scale is exact in bf16, so the result matches
//     the reference kernel.
//  B: 512-bit decode of 4 rows at a time; each 128-bit lane is one row.
//     fp4 nibbles are mapped straight to bf16 bytes with two byte tables.
#include <immintrin.h>

#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

#include "numerics.hpp"
#include "kernels.hpp"

namespace kt_nz::simd {

namespace {

inline __m512i table_hi() {
    alignas(16) static const uint8_t t[16] = {
        0x00, 0x3f, 0x40, 0x40, 0x40, 0x40, 0x41, 0x41,
        0x80, 0xbf, 0xc0, 0xc0, 0xc0, 0xc0, 0xc1, 0xc1};
    return _mm512_broadcast_i32x4(_mm_loadu_si128(reinterpret_cast<const __m128i*>(t)));
}
inline __m512i table_lo() {
    alignas(16) static const uint8_t t[16] = {
        0x00, 0x80, 0x00, 0x40, 0x80, 0xc0, 0x00, 0x40,
        0x00, 0x80, 0x00, 0x40, 0x80, 0xc0, 0x00, 0x40};
    return _mm512_broadcast_i32x4(_mm_loadu_si128(reinterpret_cast<const __m128i*>(t)));
}

inline const float* scale_table() {
    static const std::array<float, 256> table = [] {
        std::array<float, 256> t{};
        for (int e = 0; e < 255; ++e) t[e] = std::ldexp(1.f, e - 128);
        t[255] = 0.f;
        return t;
    }();
    return table.data();
}

// 4 scales -> 16 fp32 lanes, 4 lanes per row (matches the 4 fp32 lanes per
// row produced by the lane-major dpbf16 layout)
inline __m512 scale_vec(float s0, float s1, float s2, float s3) {
    const __m512i idx = _mm512_setr_epi32(0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3);
    const __m128 v = _mm_setr_ps(s0, s1, s2, s3);
    return _mm512_permutexvar_ps(idx, _mm512_insertf32x4(_mm512_setzero_ps(), v, 0));
}

// sum the 4 fp32 inside each 128-bit lane; out[r] gets lane r's sum
inline void store_lane_sums(__m512 v, float* out) {
    __m512 a = _mm512_add_ps(v, _mm512_shuffle_ps(v, v, _MM_SHUFFLE(1, 0, 3, 2)));
    a = _mm512_add_ps(a, _mm512_shuffle_ps(a, a, _MM_SHUFFLE(2, 3, 0, 1)));
    alignas(64) float tmp[16];
    _mm512_store_ps(tmp, a);
    out[0] = tmp[0];
    out[1] = tmp[4];
    out[2] = tmp[8];
    out[3] = tmp[12];
}

// decode one row (16 packed bytes = 32 fp4) to 32 bf16 in one zmm
inline __m512 decode_row(const uint8_t* w, __m512i hi_tab, __m512i lo_tab) {
    const __m128i raw = _mm_loadu_si128(reinterpret_cast<const __m128i*>(w));
    const __m128i mask = _mm_set1_epi8(0x0f);
    const __m128i lo = _mm_and_si128(raw, mask);
    const __m128i hi = _mm_and_si128(_mm_srli_epi16(raw, 4), mask);
    const __m128i ilo = _mm_unpacklo_epi8(lo, hi);
    const __m128i ihi = _mm_unpackhi_epi8(lo, hi);
    const __m128i htab = _mm512_castsi512_si128(hi_tab);
    const __m128i ltab = _mm512_castsi512_si128(lo_tab);
    const __m128i h0 = _mm_shuffle_epi8(htab, ilo);
    const __m128i l0 = _mm_shuffle_epi8(ltab, ilo);
    const __m128i b0 = _mm_unpacklo_epi8(l0, h0);
    const __m128i b1 = _mm_unpackhi_epi8(l0, h0);
    const __m128i h1 = _mm_shuffle_epi8(htab, ihi);
    const __m128i l1 = _mm_shuffle_epi8(ltab, ihi);
    const __m128i b2 = _mm_unpacklo_epi8(l1, h1);
    const __m128i b3 = _mm_unpackhi_epi8(l1, h1);
    const __m256i low = _mm256_inserti128_si256(_mm256_castsi128_si256(b0), b1, 1);
    const __m256i high = _mm256_inserti128_si256(_mm256_castsi128_si256(b2), b3, 1);
    return (__m512)_mm512_inserti64x4(_mm512_castsi256_si512(low), high, 1);
}

}  // namespace

void prepare(float* x, uint16_t* out, int size) {
    kt_match_npu::quant_dequant_mxfp8(x, size);
    for (int i = 0; i < size; i += 32) {
        const auto a = _mm512_cvtne2ps_pbh(_mm512_loadu_ps(x + i + 16), _mm512_loadu_ps(x + i));
        _mm512_storeu_si512(out + i, (__m512i)a);
    }
}

template <int Tokens>
__attribute__((noinline))
void project(const uint8_t* weights, const uint8_t* scales, int n, int groups,
             int first, int rows, const InputTile& x, const OutputTile& y) {
    const int quads = rows / 4;
    const int tail = rows - quads * 4;
    struct alignas(64) Acc { __m512 v[4]; };
    std::vector<Acc> acc(size_t(quads) * Tokens);
    for (auto& a : acc)
        for (int k = 0; k < 4; ++k) a.v[k] = _mm512_setzero_ps();
    __m512 tail_acc[3][Tokens];
    for (int r = 0; r < tail; ++r)
        for (int t = 0; t < Tokens; ++t) tail_acc[r][t] = _mm512_setzero_ps();

    const __m512i hi_tab = table_hi();
    const __m512i lo_tab = table_lo();
    const __m512i mask = _mm512_set1_epi8(0x0f);
    const float* sl = scale_table();
    const __m512 zero = _mm512_setzero_ps();

    for (int g = 0; g < groups; ++g) {
        const uint8_t* wg = weights + (size_t(g) * n + first) * 16;
        const uint8_t* sg = scales + size_t(first) * groups + g;

        // broadcast the 4 chunks of the group's 32 activations to all lanes
        __m512 act[Tokens][4];
        for (int t = 0; t < Tokens; ++t) {
            const uint16_t* xt = x[t] + g * 32;
            for (int k = 0; k < 4; ++k)
                act[t][k] = (__m512)_mm512_broadcast_i32x4(
                    _mm_loadu_si128(reinterpret_cast<const __m128i*>(xt + k * 8)));
        }

        for (int q = 0; q < quads; ++q) {
            const __m512i raw = _mm512_loadu_si512(wg + size_t(q * 4) * 16);
            const __m512i lo = _mm512_and_si512(raw, mask);
            const __m512i hi = _mm512_and_si512(_mm512_srli_epi16(raw, 4), mask);
            const __m512i ilo = _mm512_unpacklo_epi8(lo, hi);  // weights 0..15 per row
            const __m512i ihi = _mm512_unpackhi_epi8(lo, hi);  // weights 16..31 per row
            const __m512i w0h = _mm512_shuffle_epi8(hi_tab, ilo);
            const __m512i w0l = _mm512_shuffle_epi8(lo_tab, ilo);
            const __m512i a0 = _mm512_unpacklo_epi8(w0l, w0h);  // weights 0..7
            const __m512i a1 = _mm512_unpackhi_epi8(w0l, w0h);  // weights 8..15
            const __m512i w1h = _mm512_shuffle_epi8(hi_tab, ihi);
            const __m512i w1l = _mm512_shuffle_epi8(lo_tab, ihi);
            const __m512i a2 = _mm512_unpacklo_epi8(w1l, w1h);  // weights 16..23
            const __m512i a3 = _mm512_unpackhi_epi8(w1l, w1h);  // weights 24..31

            const int r0 = q * 4;
            const __m512 sc = scale_vec(
                sl[sg[size_t(r0 + 0) * groups]], sl[sg[size_t(r0 + 1) * groups]],
                sl[sg[size_t(r0 + 2) * groups]], sl[sg[size_t(r0 + 3) * groups]]);
            for (int t = 0; t < Tokens; ++t) {
                Acc& dst = acc[size_t(q) * Tokens + t];
                dst.v[0] = _mm512_fmadd_ps(_mm512_dpbf16_ps(zero, (__m512bh)a0, (__m512bh)act[t][0]), sc, dst.v[0]);
                dst.v[1] = _mm512_fmadd_ps(_mm512_dpbf16_ps(zero, (__m512bh)a1, (__m512bh)act[t][1]), sc, dst.v[1]);
                dst.v[2] = _mm512_fmadd_ps(_mm512_dpbf16_ps(zero, (__m512bh)a2, (__m512bh)act[t][2]), sc, dst.v[2]);
                dst.v[3] = _mm512_fmadd_ps(_mm512_dpbf16_ps(zero, (__m512bh)a3, (__m512bh)act[t][3]), sc, dst.v[3]);
            }
        }

        for (int r = 0; r < tail; ++r) {
            const int row = quads * 4 + r;
            const __m512 sc = _mm512_set1_ps(sl[sg[size_t(row) * groups]]);
            const __m512 w = decode_row(wg + size_t(row) * 16, hi_tab, lo_tab);
            for (int t = 0; t < Tokens; ++t) {
                const __m512 a = (__m512)_mm512_loadu_si512(x[t] + g * 32);
                tail_acc[r][t] = _mm512_fmadd_ps(
                    _mm512_dpbf16_ps(zero, (__m512bh)w, (__m512bh)a), sc, tail_acc[r][t]);
            }
        }
    }

    for (int q = 0; q < quads; ++q) {
        for (int t = 0; t < Tokens; ++t) {
            float s[4];
            const Acc& a = acc[size_t(q) * Tokens + t];
            __m512 sum = _mm512_add_ps(_mm512_add_ps(a.v[0], a.v[1]), _mm512_add_ps(a.v[2], a.v[3]));
            store_lane_sums(sum, s);
            for (int r = 0; r < 4; ++r) y[t][q * 4 + r] = s[r];
        }
    }
    for (int r = 0; r < tail; ++r)
        for (int t = 0; t < Tokens; ++t)
            y[t][quads * 4 + r] = _mm512_reduce_add_ps(tail_acc[r][t]);
}

void project(const uint8_t* w, const uint8_t* s, int n, int groups, int first, int rows,
             const InputTile& x, const OutputTile& y, int tokens) {
    switch (tokens) {
    case 1: return project<1>(w, s, n, groups, first, rows, x, y);
    case 2: return project<2>(w, s, n, groups, first, rows, x, y);
    case 3: return project<3>(w, s, n, groups, first, rows, x, y);
    case 4: return project<4>(w, s, n, groups, first, rows, x, y);
    case 5: return project<5>(w, s, n, groups, first, rows, x, y);
    case 6: return project<6>(w, s, n, groups, first, rows, x, y);
    }
}

}  // namespace kt_nz::simd
