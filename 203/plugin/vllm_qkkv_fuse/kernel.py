"""JIT kernel: fused qk RMSNorm + RoPE + paged KV store (bf16 KV).

Replaces the pair [rms_norm_qk_rotary_embedding, reshape_and_cache_flash]
with one kernel: per (token, head) it normalizes (Q and K), applies neoX RoPE,
writes Q/K outputs, and scatters K/V into the paged KV cache. When the caller
passes key=None to the attention impl afterwards, the backend skips its own
cache store (ilu_flash_attn.py: key/value None path), so the store happens
exactly once.
"""

import os

import torch
from torch.utils.cpp_extension import load_inline

os.environ.setdefault("TORCH_EXTENSIONS_DIR", "/home/qch/1204analysis/qkkv/build")

_CPP = r"""
#include <torch/extension.h>

std::vector<torch::Tensor> qk_rms_rope_store(
    torch::Tensor q, torch::Tensor k, torch::Tensor v,
    torch::Tensor wq, torch::Tensor wk,
    torch::Tensor cos, torch::Tensor sin,
    torch::Tensor slot_mapping, torch::Tensor kv_cache, double eps);
"""

_CUDA = r"""
#include <torch/extension.h>
#include <ATen/cuda/CUDAContext.h>
#include <cuda_runtime.h>

__device__ __forceinline__ float bf2f(unsigned short b) {
    unsigned int u = (unsigned int)b << 16;
    return __uint_as_float(u);
}

__device__ __forceinline__ unsigned short f2bf(float f) {
    unsigned int u = __float_as_uint(f);
    unsigned int r = (u + 0x7FFFu + ((u >> 16) & 1u)) >> 16;
    return (unsigned short)r;
}

// One block per (token, q/k/v head) row, D threads (D = head_dim).
template <typename TIDX>
__global__ void qk_rms_rope_store_kernel(
    const unsigned short* __restrict__ q, long long q_rs,
    const unsigned short* __restrict__ k, long long k_rs,
    const unsigned short* __restrict__ v, long long v_rs,
    const unsigned short* __restrict__ wq,
    const unsigned short* __restrict__ wk,
    const unsigned short* __restrict__ cosb,
    const unsigned short* __restrict__ sinb,
    const TIDX* __restrict__ slots,
    unsigned short* __restrict__ q_out,
    unsigned short* __restrict__ k_out,
    unsigned short* __restrict__ k_cache,
    unsigned short* __restrict__ v_cache,
    int Hq, int Hk, int D, int bs, float eps)
{
    const int T = Hq + 2 * Hk;
    const int b = blockIdx.x;
    const int t = b / T;
    const int r = b - t * T;
    const int i = threadIdx.x;
    const int half = D >> 1;

    if (r >= Hq + Hk) {  // V: raw copy into cache
        const int h = r - Hq - Hk;
        const TIDX slot = slots[t];
        if (slot >= 0) {
            const long long blk = (long long)slot / bs;
            const long long pos = (long long)slot - blk * (long long)bs;
            const long long ci = ((blk * Hk + h) * (long long)bs + pos) * D + i;
            v_cache[ci] = v[(long long)t * v_rs + (long long)h * D + i];
        }
        return;
    }

    const bool is_q = (r < Hq);
    const int h = is_q ? r : (r - Hq);
    const long long row = (long long)t * (is_q ? q_rs : k_rs) + (long long)h * D;
    const unsigned short* src = is_q ? q : k;

    const float x = bf2f(src[row + i]);

    __shared__ float red[32];
    __shared__ float ybuf[256];
    const int lane = i & 31;
    const int wid = i >> 5;
    const int nwarps = (blockDim.x + 31) >> 5;

    float acc = x * x;
    #pragma unroll
    for (int off = 16; off > 0; off >>= 1)
        acc += __shfl_down_sync(0xffffffffu, acc, off);
    if (lane == 0) red[wid] = acc;
    __syncthreads();
    if (i == 0) {
        float s = 0.f;
        for (int j = 0; j < nwarps; ++j) s += red[j];
        red[0] = rsqrtf(s / (float)D + eps);
    }
    __syncthreads();

    const float y = x * red[0] * bf2f((is_q ? wq : wk)[i]);
    ybuf[i] = y;
    __syncthreads();

    const float yp = ybuf[i < half ? i + half : i - half];
    const float c = bf2f(cosb[(long long)t * D + i]);
    const float s = bf2f(sinb[(long long)t * D + i]);
    const float out = (i < half) ? (y * c - yp * s) : (y * c + yp * s);

    if (is_q) {
        q_out[(long long)t * Hq * D + (long long)h * D + i] = f2bf(out);
    } else {
        k_out[(long long)t * Hk * D + (long long)h * D + i] = f2bf(out);
        const TIDX slot = slots[t];
        if (slot >= 0) {
            const long long blk = (long long)slot / bs;
            const long long pos = (long long)slot - blk * (long long)bs;
            const long long ci = ((blk * Hk + h) * (long long)bs + pos) * D + i;
            k_cache[ci] = f2bf(out);
        }
    }
}

static inline void check_bf16(const torch::Tensor& t, const char* name) {
    TORCH_CHECK(t.scalar_type() == at::kBFloat16, name, " must be bf16");
    TORCH_CHECK(t.is_cuda(), name, " must be on cuda");
    TORCH_CHECK(t.is_contiguous() || t.stride(-1) == 1, name, " last dim not contiguous");
}

std::vector<torch::Tensor> qk_rms_rope_store(
    torch::Tensor q, torch::Tensor k, torch::Tensor v,
    torch::Tensor wq, torch::Tensor wk,
    torch::Tensor cos, torch::Tensor sin,
    torch::Tensor slot_mapping, torch::Tensor kv_cache, double eps)
{
    check_bf16(q, "q"); check_bf16(k, "k"); check_bf16(v, "v");
    check_bf16(wq, "wq"); check_bf16(wk, "wk");
    check_bf16(cos, "cos"); check_bf16(sin, "sin"); check_bf16(kv_cache, "kv_cache");
    TORCH_CHECK(q.dim() == 2 && k.dim() == 2 && v.dim() == 2, "q/k/v must be 2D");
    TORCH_CHECK(kv_cache.dim() == 5 && kv_cache.size(0) == 2,
                "kv_cache must be [2, nb, kv_heads, block_size, head_dim]");

    const int N = (int)q.size(0);
    const int D = (int)cos.size(1);
    TORCH_CHECK(D >= 32 && D <= 256 && (D % 32) == 0, "unsupported head_dim ", D);
    TORCH_CHECK(q.size(1) % D == 0 && k.size(1) % D == 0 && v.size(1) % D == 0,
                "sizes not divisible by head_dim");
    const int Hq = (int)q.size(1) / D;
    const int Hk = (int)k.size(1) / D;
    TORCH_CHECK(v.size(1) == Hk * D, "v head count mismatch");
    TORCH_CHECK(wq.numel() == D && wk.numel() == D, "norm weight size mismatch");
    TORCH_CHECK(cos.size(0) == N && sin.size(0) == N, "cos/sin token mismatch");
    TORCH_CHECK(slot_mapping.dim() == 1 && slot_mapping.numel() >= N,
                "slot_mapping too short");

    auto k_cache = kv_cache.select(0, 0);
    auto v_cache = kv_cache.select(0, 1);
    TORCH_CHECK(k_cache.size(1) == Hk && k_cache.size(3) == D, "cache shape mismatch");
    const int bs = (int)k_cache.size(2);

    auto q_out = torch::empty({N, Hq * D}, q.options());
    auto k_out = torch::empty({N, Hk * D}, k.options());

    const int T = Hq + 2 * Hk;
    dim3 grid(N * T);
    dim3 block(D);
    auto stream = at::cuda::getCurrentCUDAStream();

    if (slot_mapping.scalar_type() == at::kLong) {
        qk_rms_rope_store_kernel<int64_t><<<grid, block, 0, stream>>>(
            (const unsigned short*)q.data_ptr(), (long long)q.stride(0),
            (const unsigned short*)k.data_ptr(), (long long)k.stride(0),
            (const unsigned short*)v.data_ptr(), (long long)v.stride(0),
            (const unsigned short*)wq.data_ptr(),
            (const unsigned short*)wk.data_ptr(),
            (const unsigned short*)cos.data_ptr(),
            (const unsigned short*)sin.data_ptr(),
            slot_mapping.data_ptr<int64_t>(),
            (unsigned short*)q_out.data_ptr(),
            (unsigned short*)k_out.data_ptr(),
            (unsigned short*)k_cache.data_ptr(),
            (unsigned short*)v_cache.data_ptr(),
            Hq, Hk, D, bs, (float)eps);
    } else if (slot_mapping.scalar_type() == at::kInt) {
        qk_rms_rope_store_kernel<int32_t><<<grid, block, 0, stream>>>(
            (const unsigned short*)q.data_ptr(), (long long)q.stride(0),
            (const unsigned short*)k.data_ptr(), (long long)k.stride(0),
            (const unsigned short*)v.data_ptr(), (long long)v.stride(0),
            (const unsigned short*)wq.data_ptr(),
            (const unsigned short*)wk.data_ptr(),
            (const unsigned short*)cos.data_ptr(),
            (const unsigned short*)sin.data_ptr(),
            slot_mapping.data_ptr<int32_t>(),
            (unsigned short*)q_out.data_ptr(),
            (unsigned short*)k_out.data_ptr(),
            (unsigned short*)k_cache.data_ptr(),
            (unsigned short*)v_cache.data_ptr(),
            Hq, Hk, D, bs, (float)eps);
    } else {
        TORCH_CHECK(false, "slot_mapping must be int32/int64");
    }
    return {q_out, k_out};
}
"""

_MOD = None


def get_module():
    global _MOD
    if _MOD is None:
        _MOD = load_inline(
            name="qkkv_fuse_v1",
            cpp_sources=_CPP,
            cuda_sources=_CUDA,
            functions=["qk_rms_rope_store"],
            extra_cuda_cflags=["-O2"],
            verbose=True,
        )
    return _MOD
