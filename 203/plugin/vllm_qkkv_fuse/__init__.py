"""Env-gated plugin: fused qk RMSNorm + RoPE + bf16 paged KV store.

Loaded as a vLLM general plugin only when this package is on PYTHONPATH.
Inert unless VLLM_FUSE_QK_KVSTORE=1. The fused kernel produces Q/K and writes
the KV cache, after which the attention impl is called with key=None so it
skips its own reshape_and_cache.

Stacks on top of the prefill fuse plugin: when VLLM_FUSE_QK_ROPE=1 is also
set, this plugin makes sure vllm_prefill_fuse has patched the model, keeps its
attention forward as the fallback, and installs the qkkv forward on top. Pure
decode steps take the fused kernel plus Q/K outputs; prefill and mixed steps
fall through to the v2 forward unchanged.

Fused path applies only on pure-decode steps with a bf16 KV cache; any unmet
assumption falls back to the v2/original rms_norm_qk_rotary_embedding +
attention(key, value) path.
"""

import os

import torch

_HIT: list[str] = []
_STEP_TOKEN = 0
_STEP_CACHE = None
_TAB_CACHE: dict = {}


def _on(name: str) -> bool:
    return os.getenv(name, "0").lower() in ("1", "on", "true")


def _mark(tag: str) -> None:
    if tag not in _HIT:
        _HIT.append(tag)
        print(f"QKKV_FUSE hit: {tag}", flush=True)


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


def _fused_metadata(self):
    """Return attn metadata when the fused store path is safe, else None.

    Called before qkv_proj so that a miss can fall through to the fallback
    forward without wasting a projection.
    """
    a = self.attn
    if not getattr(a, "use_direct_call", False):
        return None
    kvc = getattr(a, "kv_cache", None)
    if not torch.is_tensor(kvc) or kvc.dim() != 5 or kvc.size(0) != 2:
        return None
    if kvc.dtype != torch.bfloat16:
        return None
    try:
        from vllm.forward_context import get_forward_context

        md = get_forward_context().attn_metadata
        if isinstance(md, dict):
            md = md.get(a.layer_name)
    except Exception:
        return None
    if md is None or getattr(md, "num_prefills", 0) != 0:
        return None
    if getattr(md, "num_decodes", 0) <= 0 or getattr(md, "use_cascade", False):
        return None
    sm = getattr(md, "slot_mapping", None)
    if not torch.is_tensor(sm) or sm.dim() != 1:
        return None
    return md


def _apply_attn(fallback_forward=None) -> None:
    global _STEP_TOKEN
    import vllm.model_executor.models.qwen3 as qwen3
    from ixformer.inference.functions import rms_norm_qk_rotary_embedding

    from vllm_qkkv_fuse.kernel import get_module

    model_cls = qwen3.Qwen3Model
    attn_cls = qwen3.Qwen3Attention
    orig_model_forward = model_cls.forward
    orig_attn_forward = fallback_forward or attn_cls.forward

    def _model_forward_step(self, *args, **kwargs):
        global _STEP_TOKEN
        _STEP_TOKEN += 1
        return orig_model_forward(self, *args, **kwargs)

    def _rope_ok(self):
        re = self.rotary_emb
        return (
            hasattr(re, "cos_sin_cache")
            and getattr(re, "rotary_dim", -1) == self.head_dim
            and getattr(re, "is_neox_style", False)
        )

    def _orig_path(self, cos, sin, q3, k3, q_shape, k_shape, v):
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
        return self.attn(out_q.view(q_shape), out_k.view(k_shape), v)

    def _attn_forward_fused(self, positions, hidden_states):
        if not _rope_ok(self):
            return orig_attn_forward(self, positions, hidden_states)
        md = _fused_metadata(self)
        if md is None:
            return orig_attn_forward(self, positions, hidden_states)
        qkv, _ = self.qkv_proj(hidden_states)
        q, k, v = qkv.split([self.q_size, self.kv_size, self.kv_size], dim=-1)
        q_shape = q.shape
        k_shape = k.shape
        q3 = q.view(*q.shape[:-1], q.shape[-1] // self.head_dim, self.head_dim)
        k3 = k.view(*k.shape[:-1], k.shape[-1] // self.head_dim, self.head_dim)
        cos, sin = _qk_rope_cos_sin(self, positions, q3.shape[0], q.dtype)
        sm = md.slot_mapping
        if (
            q.dtype != torch.bfloat16
            or v.dtype != torch.bfloat16
            or sm.numel() < q3.shape[0]
        ):
            _mark("orig_qkrope")
            attn_output = _orig_path(self, cos, sin, q3, k3, q_shape, k_shape, v)
        else:
            try:
                q_out, k_out = get_module().qk_rms_rope_store(
                    q,
                    k,
                    v,
                    self.q_norm.weight.data,
                    self.k_norm.weight.data,
                    cos,
                    sin,
                    sm,
                    self.attn.kv_cache,
                    float(self.q_norm.variance_epsilon),
                )
                _mark("fused_qk_kvstore")
                attn_output = self.attn(q_out, None, None)
            except Exception as e:  # noqa: BLE001
                _mark("fused_exc_fallback")
                print(f"QKKV_FUSE fused path failed, fallback: {e!r}", flush=True)
                attn_output = _orig_path(self, cos, sin, q3, k3, q_shape, k_shape, v)
        output, _ = self.o_proj(attn_output)
        return output

    model_cls.forward = _model_forward_step
    attn_cls.forward = _attn_forward_fused
    print("QKKV_FUSE plugin enabled (qk norm+rope+kv store fusion)", flush=True)


def register() -> None:
    if not _on("VLLM_FUSE_QK_KVSTORE"):
        return
    fallback = None
    if _on("VLLM_FUSE_QK_ROPE"):
        try:
            import vllm.model_executor.models.qwen3 as qwen3
            import vllm_prefill_fuse as pf

            attn_cls = qwen3.Qwen3Attention
            if getattr(attn_cls.forward, "__module__", "") != pf.__name__:
                pf.register()
            if getattr(attn_cls.forward, "__module__", "") != pf.__name__:
                raise RuntimeError("vllm_prefill_fuse did not patch attention forward")
            fallback = attn_cls.forward
        except Exception as e:  # noqa: BLE001
            print(f"QKKV_FUSE skipped: cannot stack on VLLM_FUSE_QK_ROPE ({e!r})", flush=True)
            return
    try:
        _apply_attn(fallback)
    except Exception as e:  # noqa: BLE001
        print(f"QKKV_FUSE patch skipped: {e!r}", flush=True)
