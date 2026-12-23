// A2: reference loop structure; E8M0 scale folded into fp32 accumulators;
// 4 independent accumulators per row (one per group chunk) to break the
// vdpbf16ps dependency chain.
#include <immintrin.h>

#include <array>
#include <cmath>
#include <cstdint>

#include "numerics.hpp"
#include "kernels.hpp"

namespace kt_nz::simd {

using ActivationBlock=__m512bh;
using Decoded=__m512bh;
struct Partial { __m512 value; };

// fp4 nibble -> bf16 via two byte tables (high byte, low byte), same 32 values
// in one zmm as the reference layout (weights 0..31 in order).
inline __m128i table_hi_128() {
    alignas(16) static const uint8_t t[16] = {
        0x00, 0x3f, 0x40, 0x40, 0x40, 0x40, 0x41, 0x41,
        0x80, 0xbf, 0xc0, 0xc0, 0xc0, 0xc0, 0xc1, 0xc1};
    return _mm_loadu_si128(reinterpret_cast<const __m128i*>(t));
}
inline __m128i table_lo_128() {
    alignas(16) static const uint8_t t[16] = {
        0x00, 0x80, 0x00, 0x40, 0x80, 0xc0, 0x00, 0x40,
        0x00, 0x80, 0x00, 0x40, 0x80, 0xc0, 0x00, 0x40};
    return _mm_loadu_si128(reinterpret_cast<const __m128i*>(t));
}
inline Decoded decode_unscaled(const uint8_t* w) {
    const auto mask=_mm_set1_epi8(15);
    const auto bits=_mm_loadu_si128(reinterpret_cast<const __m128i*>(w));
    const auto lo=_mm_and_si128(bits,mask);
    const auto hi=_mm_and_si128(_mm_srli_epi16(bits,4),mask);
    const auto ilo=_mm_unpacklo_epi8(lo,hi);
    const auto ihi=_mm_unpackhi_epi8(lo,hi);
    const auto ht=table_hi_128(), lt=table_lo_128();
    const auto h0=_mm_shuffle_epi8(ht,ilo);
    const auto l0=_mm_shuffle_epi8(lt,ilo);
    const auto h1=_mm_shuffle_epi8(ht,ihi);
    const auto l1=_mm_shuffle_epi8(lt,ihi);
    const auto b0=_mm_unpacklo_epi8(l0,h0);
    const auto b1=_mm_unpackhi_epi8(l0,h0);
    const auto b2=_mm_unpacklo_epi8(l1,h1);
    const auto b3=_mm_unpackhi_epi8(l1,h1);
    const auto low=_mm256_inserti128_si256(_mm256_castsi128_si256(b0),b1,1);
    const auto high=_mm256_inserti128_si256(_mm256_castsi128_si256(b2),b3,1);
    return (Decoded)_mm512_inserti64x4(_mm512_castsi256_si512(low),high,1);
}
inline ActivationBlock load_activation(const uint16_t* x) {
    return (ActivationBlock)_mm512_loadu_si512(x);
}
inline float reduce(const Partial& s) { return _mm512_reduce_add_ps(s.value); }

inline __m512 scale_vec(uint8_t e) {
    // E8M0: reference scale = 2^(e-128) (e=0 -> 2^-128, e=255 -> 0).
    const uint32_t bits = e == 0 ? 0x00200000u : (e == 255 ? 0u : (uint32_t(e - 1) << 23));
    return _mm512_set1_ps(*reinterpret_cast<const float*>(&bits));
}

void prepare(float* x,uint16_t* out,int size) {
    kt_match_npu::quant_dequant_mxfp8(x,size);
    for (int i=0; i<size; i+=32) {
        const auto a=_mm512_cvtne2ps_pbh(_mm512_loadu_ps(x+i+16),_mm512_loadu_ps(x+i));
        _mm512_storeu_si512(out+i,(__m512i)a);
    }
}

template<int Tokens>
__attribute__((noinline))
void project(const uint8_t* weights,const uint8_t* scales,int n,int groups,
             int first,int rows,const InputTile& x,const OutputTile& y) {
    constexpr int Groups=4;
    const __m512 zero = _mm512_setzero_ps();
    std::array<std::array<std::array<Partial,Tokens>,Groups>,kRowsPerJob> sums;
    for (int r=0; r<rows; ++r)
        for (int k=0; k<Groups; ++k)
            for (int t=0; t<Tokens; ++t) sums[r][k][t].value = zero;
    for (int group=0; group<groups; group+=Groups) {
        const auto* w=weights+(size_t(group)*n+first)*16;
        const auto* s=scales+size_t(first)*groups+group;
        const int kg = std::min(Groups,groups-group);
        for (int r=0; r<rows; ++r) {
            for (int k=0; k<kg; ++k) {
                const auto* wk=w+(size_t(k)*n+r)*16;
                const auto wt=decode_unscaled(wk);
                const __m512 sc=scale_vec(s[size_t(r)*groups+k]);
                for (int t=0; t<Tokens; ++t) {
                    const auto a=load_activation(x[t]+(group+k)*32);
                    sums[r][k][t].value = _mm512_fmadd_ps(
                        _mm512_dpbf16_ps(zero, wt, a), sc, sums[r][k][t].value);
                }
            }
        }
    }
    for (int r=0; r<rows; ++r)
        for (int t=0; t<Tokens; ++t) {
            __m512 v = _mm512_add_ps(_mm512_add_ps(sums[r][0][t].value, sums[r][1][t].value),
                                     _mm512_add_ps(sums[r][2][t].value, sums[r][3][t].value));
            y[t][r]=reduce(Partial{v});
        }
}

void project(const uint8_t* w,const uint8_t* s,int n,int groups,int first,int rows,
             const InputTile& x,const OutputTile& y,int tokens) {
    switch (tokens) {
    case 1: return project<1>(w,s,n,groups,first,rows,x,y);
    case 2: return project<2>(w,s,n,groups,first,rows,x,y);
    case 3: return project<3>(w,s,n,groups,first,rows,x,y);
    case 4: return project<4>(w,s,n,groups,first,rows,x,y);
    case 5: return project<5>(w,s,n,groups,first,rows,x,y);
    case 6: return project<6>(w,s,n,groups,first,rows,x,y);
    }
}

}  // namespace kt_nz::simd
