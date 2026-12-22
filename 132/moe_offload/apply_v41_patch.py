#!/usr/bin/env python3
"""Apply minimal V4.1 support patches to the qin-chenghan vllm-ascend fork.

Idempotent: running twice is a no-op. Touches only:
  - vllm_ascend/distributed/expert_transfer/expert_offload_config.py
  - vllm_ascend/distributed/expert_transfer/cpu_moe.py
"""
from __future__ import annotations

import sys
from pathlib import Path

REPO = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/home/qch/moe-offload/vllm-ascend")
CFG = REPO / "vllm_ascend/distributed/expert_transfer/expert_offload_config.py"
CPU_MOE = REPO / "vllm_ascend/distributed/expert_transfer/cpu_moe.py"

V4_TYPES = ("deepseek_v4", "deepseek_v41", "deepseek_v41_text", "deepseek_v4.1", "deepseek_v4.1_text")


def patch_config() -> bool:
    text = CFG.read_text()
    if "V41_MARKER" in text:
        return False

    old_model_check = (
        '        if getattr(vllm_config.model_config.hf_text_config, "model_type", None) != "deepseek_v4":\n'
        '            raise ValueError("CPU MoE requires DeepSeek V4")\n'
    )
    new_model_check = (
        "        # V41_MARKER: accept DeepSeek V4 and V4.1 model types\n"
        "        _hf_text_type = getattr(vllm_config.model_config.hf_text_config, \"model_type\", None)\n"
        "        _hf_root_type = getattr(vllm_config.model_config.hf_config, \"model_type\", None)\n"
        f"        _cpu_moe_model_types = {V4_TYPES!r}\n"
        "        if _hf_text_type not in _cpu_moe_model_types and _hf_root_type not in _cpu_moe_model_types:\n"
        "            raise ValueError(\"CPU MoE requires DeepSeek V4 or V4.1\")\n"
    )
    if old_model_check not in text:
        raise SystemExit("patch_config: model_type check block not found (fork changed?)")
    text = text.replace(old_model_check, new_model_check)

    old_dspark = (
        "        is_dspark = (\n"
        '            speculative_method == "dspark"\n'
        '            and getattr(draft_hf_config, "model_type", None) == "deepseek_v4"\n'
        '            and getattr(draft_hf_config, "architectures", None) == ["DSparkDraftModel"]\n'
        "        )\n"
    )
    new_dspark = (
        "        # V41_MARKER: allow DeepSeek V4 and V4.1 DSpark draft architecture\n"
        "        _draft_model_type = getattr(draft_hf_config, \"model_type\", None)\n"
        "        _draft_archs = list(getattr(draft_hf_config, \"architectures\", None) or [])\n"
        "        _is_dspark_draft_arch = (\n"
        "            (_draft_model_type in (\"deepseek_v4\",) and _draft_archs == [\"DSparkDraftModel\"])\n"
        "            or (_draft_model_type in (\"deepseek_v41\", \"deepseek_v41_text\")\n"
        "                and \"DeepseekV41DSparkModel\" in _draft_archs)\n"
        "        )\n"
        "        is_dspark = speculative_method == \"dspark\" and _is_dspark_draft_arch\n"
    )
    if old_dspark not in text:
        raise SystemExit("patch_config: dspark check block not found (fork changed?)")
    text = text.replace(old_dspark, new_dspark)

    CFG.write_text(text)
    return True


def patch_cpu_moe() -> bool:
    text = CPU_MOE.read_text()
    if "V41_MARKER" in text:
        return False
    old = (
        "        if config.prefetch_enabled:\n"
        "            from vllm_ascend.models.deepseek_v4.model import DeepseekV4MoE\n"
        "\n"
        "            ordered = [\n"
        "                (parent, layer)\n"
        "                for parent in model.modules()\n"
        "                if isinstance(parent, DeepseekV4MoE)\n"
        "                for layer in parent.experts.modules()\n"
        "                if layer in bound\n"
        "            ]\n"
    )
    new = (
        "        if config.prefetch_enabled:\n"
        "            # V41_MARKER: support both DeepSeek V4 and V4.1 MoE layers\n"
        "            from vllm_ascend.models.deepseek_v4.model import DeepseekV4MoE\n"
        "\n"
        "            try:\n"
        "                from vllm_ascend.models.deepseek_v41.model import DeepseekV41MoE\n"
        "            except Exception:  # pragma: no cover - older trees\n"
        "                DeepseekV41MoE = None\n"
        "            moe_types = (DeepseekV4MoE,) if DeepseekV41MoE is None else (DeepseekV4MoE, DeepseekV41MoE)\n"
        "\n"
        "            ordered = [\n"
        "                (parent, layer)\n"
        "                for parent in model.modules()\n"
        "                if isinstance(parent, moe_types)\n"
        "                for layer in parent.experts.modules()\n"
        "                if layer in bound\n"
        "            ]\n"
    )
    if old not in text:
        raise SystemExit("patch_cpu_moe: prefetch block not found (fork changed?)")
    text = text.replace(old, new)
    CPU_MOE.write_text(text)
    return True


def main() -> None:
    changed = []
    if patch_config():
        changed.append(str(CFG))
    if patch_cpu_moe():
        changed.append(str(CPU_MOE))
    print("patched:" if changed else "already patched (no changes)")
    for c in changed:
        print("  ", c)


if __name__ == "__main__":
    main()
