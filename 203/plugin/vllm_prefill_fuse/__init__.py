"""Env-gated prefill fusions for Qwen3 W8A8 dynamic quant.

Loaded as a vLLM general plugin only when this directory is on PYTHONPATH.
Every feature is inert unless its env flag is 1:
  VLLM_PREFILL_FUSE=1   norm/rmsnorm+quant fusion and act+quant fusion
  VLLM_FUSE_QK_ROPE=1   q/k RMSNorm + RoPE fusion (gathered cos/sin cached per step)
  VLLM_FUSE_LINEAR_AR=1 row-parallel GEMM + allreduce overlap (large-token prefill)
"""

import os

import torch

import vllm.envs as envs  # noqa: F401

_PATCHED = False
_HIT: list[str] = []
_TAB_CACHE: dict[int, tuple] = {}
_STEP_TOKEN = 0
_STEP_CACHE = None


def _mark(tag: str) -> None:
    if tag not in _HIT:
        _HIT.append(tag)
        print(f"PREFILL_FUSE hit: {tag}", flush=True)


def _is_dyn_w8a8(layer) -> bool:
    scheme = getattr(layer, "scheme", None)
    if scheme is None:
        scheme = getattr(getattr(layer, "quant_method", None), "scheme", None)
    return (
        type(scheme).__name__ == "IluCompressedTensorsW8A8Int8"
        and not getattr(scheme, "is_static_input_scheme", True)
        and getattr(layer, "weight", None) is not None
        and layer.weight.dtype == torch.int8
    )


def _apply_mlp_dec(qwen3) -> None:
    from ixformer.inference.functions import (
        residual_rms_norm_with_quant,
        silu_and_mul_quant,
    )

    mlp_cls = qwen3.Qwen3MLP
    dec_cls = qwen3.Qwen3DecoderLayer
    orig_mlp_forward = mlp_cls.forward

    def _norm_quant(norm, consumer, x, residual):
        if not _is_dyn_w8a8(consumer):
            if residual is None:
                return norm(x), x
            return norm(x, residual)
        q, _, new_residual, scale = residual_rms_norm_with_quant(
            x,
            norm.weight,
            residual=residual,
            eps=norm.variance_epsilon,
            return_normed=False,
        )
        _mark("norm_quant")
        return (q, scale, x.dtype), new_residual

    global_force_small = os.getenv("VLLM_FUSE_LINEAR_AR", "0") == "2"

    def _mlp_forward_fused(self, x):
        if not _is_dyn_w8a8(self.down_proj):
            return orig_mlp_forward(self, x)
        gate_up, _ = self.gate_up_proj(x)
        if global_force_small:
            x, _ = self.down_proj(self.act_fn(gate_up))
            return x
        x_q, x_s = silu_and_mul_quant(gate_up)
        x, _ = self.down_proj((x_q, x_s, gate_up.dtype))
        _mark("act_quant")
        return x

    def _dec_forward_fused(self, positions, hidden_states, residual):
        hidden_states, residual = _norm_quant(
            self.input_layernorm, self.self_attn.qkv_proj, hidden_states, residual
        )
        hidden_states = self.self_attn(
            positions=positions,
            hidden_states=hidden_states,
        )
        hidden_states, residual = _norm_quant(
            self.post_attention_layernorm,
            self.mlp.gate_up_proj,
            hidden_states,
            residual,
        )
        hidden_states = self.mlp(hidden_states)
        return hidden_states, residual

    mlp_cls.forward = _mlp_forward_fused
    dec_cls.forward = _dec_forward_fused
    qwen3._PREFILL_FUSE_PATCHED = True
    print("PREFILL_FUSE plugin enabled (norm/act fusion)", flush=True)


def _full_tables(re, dtype):
    ent = _TAB_CACHE.get(id(re))
    if ent is not None and ent[0] is re and ent[3] == dtype:
        return ent[1], ent[2]
    cs = re.cos_sin_cache
    rd = re.rotary_dim
    half = rd // 2
    cos_full = torch.cat([cs[:, :half], cs[:, :half]], dim=-1)
    sin_full = torch.cat([cs[:, half:rd], cs[:, half:rd]], dim=-1)
    cos_full = cos_full.to(dtype).contiguous()
    sin_full = sin_full.to(dtype).contiguous()
    _TAB_CACHE[id(re)] = (re, cos_full, sin_full, dtype)
    return cos_full, sin_full


def _qk_rope_cos_sin(self, positions, n_tok, dtype):
    global _STEP_CACHE
    c = _STEP_CACHE
    if c is not None and c[0] == _STEP_TOKEN and c[1] == n_tok and c[2] == dtype:
        return c[3], c[4]
    re = self.rotary_emb
    cos_full, sin_full = _full_tables(re, dtype)
    idx = positions.flatten()
    if idx.dtype != torch.long:
        idx = idx.to(torch.long)
    cos = cos_full.index_select(0, idx)
    sin = sin_full.index_select(0, idx)
    _STEP_CACHE = (_STEP_TOKEN, n_tok, dtype, cos, sin)
    return cos, sin


def _apply_attn(qwen3) -> None:
    global _STEP_TOKEN
    from ixformer.inference.functions import rms_norm_qk_rotary_embedding

    model_cls = qwen3.Qwen3Model
    attn_cls = qwen3.Qwen3Attention
    orig_model_forward = model_cls.forward
    orig_attn_forward = attn_cls.forward

    def _model_forward_step(self, *args, **kwargs):
        global _STEP_TOKEN
        _STEP_TOKEN += 1
        return orig_model_forward(self, *args, **kwargs)

    def _attn_forward_fused(self, positions, hidden_states):
        re = self.rotary_emb
        if not (
            hasattr(re, "cos_sin_cache")
            and getattr(re, "rotary_dim", -1) == self.head_dim
            and getattr(re, "is_neox_style", False)
        ):
            return orig_attn_forward(self, positions, hidden_states)
        qkv, _ = self.qkv_proj(hidden_states)
        q, k, v = qkv.split([self.q_size, self.kv_size, self.kv_size], dim=-1)
        q_shape = q.shape
        k_shape = k.shape
        q3 = q.view(*q.shape[:-1], q.shape[-1] // self.head_dim, self.head_dim)
        k3 = k.view(*k.shape[:-1], k.shape[-1] // self.head_dim, self.head_dim)
        cos, sin = _qk_rope_cos_sin(self, positions, q3.shape[0], q.dtype)
        out_q, out_k = rms_norm_qk_rotary_embedding(
            cos,
            sin,
            q3,
            k3,
            self.q_norm.weight.data,
            self.k_norm.weight.data,
            self.head_dim,
            self.q_norm.variance_epsilon,
            True,
            self.head_dim,
        )
        q = out_q.view(q_shape)
        k = out_k.view(k_shape)
        attn_output = self.attn(q, k, v)
        output, _ = self.o_proj(attn_output)
        _mark("qk_rope")
        return output

    model_cls.forward = _model_forward_step
    attn_cls.forward = _attn_forward_fused
    print("PREFILL_FUSE plugin enabled (qk_rope fusion)", flush=True)


def _apply_linear_ar(force_small: bool) -> None:
    from ixformer.inference.overlap.linear_allreduce import (
        LinearAllReduceOverlap,
        LinearAllReduceParams,
        linear_allreduce,
    )
    from vllm.distributed import get_tp_group
    from vllm.model_executor.layers.linear import RowParallelLinear

    orig_forward = RowParallelLinear.forward
    params_cache: dict[int, object] = {}
    forced = {}

    def _forced_forward(group):
        fn = forced.get(id(group))
        if fn is None:
            fn = LinearAllReduceOverlap.dispatcher(num_chunks=2, comm_group=group).forward
            forced[id(group)] = fn
        return fn

    def _row_forward_overlap(self, input_):
        if (
            torch.is_tensor(input_)
            and input_.dim() == 2
            and input_.is_contiguous()
            and input_.dtype == torch.bfloat16
            and (force_small or input_.numel() >= 4 * 1024 * 1024)
            and self.tp_size > 1
            and self.reduce_results
            and not self.skip_bias_add
            and self.bias is None
            and self.input_is_parallel
            and _is_dyn_w8a8(self)
            and getattr(getattr(self, "scheme", None), "format", "") == "NN"
        ):
            ent = params_cache.get(id(self))
            if ent is None or ent[0] is not self:
                ent = (
                    self,
                    LinearAllReduceParams(
                        quant_mode="w8a8",
                        weight=self.weight,
                        weight_scale=self.weight_scale,
                        bias=None,
                        format="NN",
                    ),
                )
                params_cache[id(self)] = ent
            params = ent[1]
            params.input = input_
            group = get_tp_group().device_group
            if force_small and input_.numel() < 4 * 1024 * 1024:
                out = _forced_forward(group)(params)
            else:
                out = linear_allreduce(params, enable_overlap=True, comm_group=group)
            _mark("linear_ar")
            return out, None
        return orig_forward(self, input_)

    RowParallelLinear.forward = _row_forward_overlap
    print("PREFILL_FUSE plugin enabled (linear_allreduce overlap)", flush=True)


def register() -> None:
    global _PATCHED
    if _PATCHED:
        return
    _PATCHED = True
    do_mlp = os.getenv("VLLM_PREFILL_FUSE", "0") == "1"
    do_qk = os.getenv("VLLM_FUSE_QK_ROPE", "0") == "1"
    do_ar = os.getenv("VLLM_FUSE_LINEAR_AR", "0") in ("1", "2")
    if not (do_mlp or do_qk or do_ar):
        return
    from vllm.model_executor.models import qwen3

    if do_mlp:
        _apply_mlp_dec(qwen3)
    if do_qk:
        _apply_attn(qwen3)
    if do_ar:
        _apply_linear_ar(os.getenv("VLLM_FUSE_LINEAR_AR", "0") == "2")
