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

// 32 nibbles -> 32 bf16 via vpermw; tables hoisted to the caller.
inline Decoded decode_unscaled(const uint8_t* w, __m512i table, __m512i interleave, __m256i mask) {
    const __m128i raw=_mm_loadu_si128(reinterpret_cast<const __m128i*>(w));
    const __m256i b=_mm256_cvtepu8_epi16(raw);
    const __m256i lo=_mm256_and_si256(b,mask);
    const __m256i hi=_mm256_and_si256(_mm256_srli_epi16(b,4),mask);
    const __m512i both=_mm512_inserti64x4(_mm512_castsi256_si512(lo),hi,1);
    const __m512i idx=_mm512_permutexvar_epi16(interleave,both);
    return (Decoded)_mm512_permutexvar_epi16(idx,table);
}
inline ActivationBlock load_activation(const uint16_t* x) {
    return (ActivationBlock)_mm512_loadu_si512(x);
}
inline float reduce(const Partial& s) { return _mm512_reduce_add_ps(s.value); }

inline const float* scale_table() {
    static const std::array<float, 256> table = [] {
        std::array<float, 256> t{};
        for (int e = 0; e < 255; ++e) t[e] = std::ldexp(1.f, e - 128);
        t[255] = 0.f;
        return t;
    }();
    return table.data();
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
    const float* sl = scale_table();
    alignas(64) static const uint16_t t[32] = {
        0x0000,0x3f80,0x4000,0x4040,0x4080,0x40c0,0x4100,0x4140,
        0x0000,0xbf80,0xc000,0xc040,0xc080,0xc0c0,0xc100,0xc140,
        0x0000,0x3f80,0x4000,0x4040,0x4080,0x40c0,0x4100,0x4140,
        0x0000,0xbf80,0xc000,0xc040,0xc080,0xc0c0,0xc100,0xc140};
    alignas(64) static const uint16_t il[32] = {
        0,16,1,17,2,18,3,19,4,20,5,21,6,22,7,23,
        8,24,9,25,10,26,11,27,12,28,13,29,14,30,15,31};
    const __m512i vtable = _mm512_load_si512(reinterpret_cast<const void*>(t));
    const __m512i vinterleave = _mm512_load_si512(reinterpret_cast<const void*>(il));
    const __m256i vmask = _mm256_set1_epi16(0x0f);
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
                const auto wt=decode_unscaled(wk, vtable, vinterleave, vmask);
                const __m512 sc=_mm512_set1_ps(sl[s[size_t(r)*groups+k]]);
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
