#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-corex5-py311}"
PREFIX="${PREFIX:-/opt/corex311}"
MODEL="${MODEL:-/home/hc/modules/Qwen3-32B-W8A8}"
BENCH="${BENCH:-/home/qch/scripts/litehost_perf}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮：写入项只有「若容器未运行则 docker start」；其余只读。"
  echo "### 不装包、不改源码、不删文件、不启动 vLLM 服务。"

  echo
  echo "== 0. 宿主快检 =="
  date
  df -h / /home | tail -2
  free -g | sed -n '1,2p'
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  echo "itr_multi_compute_engine: $(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"

  echo
  echo "== 1. 容器配置 / 上次退出原因 =="
  docker inspect "$CT" --format 'running={{.State.Running}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}} err={{.State.Error}} started={{.State.StartedAt}} finished={{.State.FinishedAt}}' 2>&1
  docker inspect "$CT" --format 'image={{.Config.Image}} cmd={{.Config.Cmd}} entry={{.Config.Entrypoint}} tty={{.Config.Tty}} open_stdin={{.Config.OpenStdin}}' 2>&1
  docker inspect "$CT" --format 'shm={{.HostConfig.ShmSize}} ipc={{.HostConfig.IpcMode}} priv={{.HostConfig.Privileged}} nano_cpus={{.HostConfig.NanoCpus}} cpuset={{.HostConfig.CpusetCpus}} mem={{.HostConfig.Memory}}' 2>&1
  docker image inspect "$(docker inspect "$CT" --format '{{.Image}}' 2>/dev/null)" --format 'tags={{.RepoTags}} created={{.Created}}' 2>&1
  echo "--- docker logs 尾部 ---"
  docker logs --tail 30 "$CT" 2>&1 | tail -30

  echo
  echo "== 2. 启动容器（仅当未运行） =="
  RUNNING=$(docker inspect "$CT" --format '{{.State.Running}}' 2>/dev/null || echo false)
  if [[ "$RUNNING" != "true" ]]; then
    echo "写入：docker start $CT"
    docker start "$CT" 2>&1
  else
    echo "容器已在运行，跳过 start"
  fi
  READY=0
  for i in $(seq 1 30); do
    if docker exec "$CT" true 2>/dev/null; then READY=1; break; fi
    sleep 1
  done
  if [[ "$READY" != "1" ]]; then
    echo "容器启动后 docker exec 仍不可用（可能 CMD=/bin/bash 无 tty 直接退出）"
    docker inspect "$CT" --format 'running={{.State.Running}} exit={{.State.ExitCode}}' 2>&1
    echo "请手动按你平时的方式启动容器后重跑本脚本。"
    # ---- 命令结束 ----
    exit 0
  fi
  echo "容器可用"

  echo
  echo "== 3. 容器环境 / 路径 =="
  docker exec "$CT" bash -lc 'id; nproc; taskset -pc $$; echo "python=$(command -v python3)"; echo "PREFIX python: $(ls -l /opt/corex311/bin/python3 2>&1)"; df -h / /home /dev/shm | tail -3' 2>&1
  echo "--- env（污染面） ---"
  docker exec "$CT" bash -lc 'env | grep -E "^(PYTHONPATH|PYTHONHOME|LD_PRELOAD|LD_AUDIT|LD_LIBRARY_PATH|TORCH_EXTENSIONS_DIR|TORCH_CUDA_ARCH_LIST|VLLM_|IXFORMER_|UMD_)" | sort' 2>&1
  echo "--- 关键路径可见性 ---"
  docker exec "$CT" bash -lc "ls -l $MODEL/config.json; ls -l $BENCH/lhctl.py; ls -ld /home/qch $BENCH/hugetext 2>/dev/null; ls -d /home/z30059427/hugetext_* 2>/dev/null || true" 2>&1
  echo "--- sitecustomize / usercustomize ---"
  docker exec "$CT" "$PREFIX/bin/python3" -c 'import sys; print("sitecustomize:", sys.modules.get("sitecustomize")); print("usercustomize:", sys.modules.get("usercustomize")); print("sys.path:"); [print(" ", p) for p in sys.path]' 2>&1

  echo
  echo "== 4. venv / 版本 / 插件链路（容器内 Python） =="
  docker exec -i -e PYTHONDONTWRITEBYTECODE=1 "$CT" "$PREFIX/bin/python3" - <<'PY' 2>&1
import os, sys, inspect
def p(k, v):
    print(f"{k}: {v}")
p("python", sys.version.split()[0])
p("exe", sys.executable)
try:
    import torch
    p("torch", torch.__version__)
    p("torch.cuda", getattr(torch.version, "cuda", None))
    ok = torch.cuda.is_available()
    p("cuda_available", ok)
    p("device_count", torch.cuda.device_count() if ok else "-")
    if ok:
        p("dev0", torch.cuda.get_device_name(0))
        p("dev0_sm", torch.cuda.get_device_properties(0).multi_processor_count)
except Exception as e:
    p("torch", f"ERR {e!r}")
try:
    import vllm
    p("vllm", vllm.__version__)
    p("vllm_path", vllm.__file__)
except Exception as e:
    p("vllm", f"ERR {e!r}")
try:
    import ixformer
    p("ixformer", str(getattr(ixformer, "__version__", "?")) + " @ " + str(getattr(ixformer, "__file__", "?")))
except Exception as e:
    p("ixformer", f"ERR {e!r}")
try:
    import importlib.metadata as md
    eps = md.entry_points()
    grp = eps.select(group="vllm.general_plugins") if hasattr(eps, "select") else eps.get("vllm.general_plugins", [])
    p("vllm.general_plugins", [f"{e.name}={e.value}" for e in grp])
except Exception as e:
    p("vllm.general_plugins", f"ERR {e!r}")
try:
    import vllm.plugins as vp
    p("vllm.plugins.load_general_plugins", hasattr(vp, "load_general_plugins"))
except Exception as e:
    p("vllm.plugins", f"ERR {e!r}")
try:
    from ixformer.inference import functions as F
    for n in ["residual_rms_norm_with_quant", "silu_and_mul_quant",
              "rms_norm_qk_rotary_embedding", "rms_norm_qk_rotary_embedding_quant_kv_store",
              "scaled_int8_quant", "single_query_attention"]:
        p("ixF." + n, hasattr(F, n))
except Exception as e:
    p("ixformer.functions", f"ERR {e!r}")
try:
    from ixformer.inference.overlap.linear_allreduce import LinearAllReduceOverlap, LinearAllReduceParams
    p("LinearAllReduceOverlap", True)
except Exception as e:
    p("LinearAllReduceOverlap", f"ERR {e!r}")
try:
    from vllm.model_executor.models import qwen3
    for n in ["Qwen3Model", "Qwen3Attention", "Qwen3DecoderLayer", "Qwen3MLP"]:
        p("qwen3." + n, hasattr(qwen3, n))
    p("Qwen3Attention.forward", str(inspect.signature(qwen3.Qwen3Attention.forward)))
    src = inspect.getsource(qwen3.Qwen3Attention)
    for name in ["rotary_emb", "q_norm", "k_norm", "qkv_proj", "o_proj",
                 "q_size", "kv_size", "layer_name", "use_direct_call", "kv_cache"]:
        p("attn_src." + name, name in src)
    src = inspect.getsource(qwen3.Qwen3MLP)
    for name in ["gate_up_proj", "down_proj", "act_fn"]:
        p("mlp_src." + name, name in src)
except Exception as e:
    p("qwen3", f"ERR {e!r}")
try:
    import vllm.distributed as vd
    p("vllm.distributed.get_tp_group", hasattr(vd, "get_tp_group"))
except Exception as e:
    p("vllm.distributed", f"ERR {e!r}")
try:
    from vllm.model_executor.layers.linear import RowParallelLinear
    p("RowParallelLinear", True)
except Exception as e:
    p("RowParallelLinear", f"ERR {e!r}")
try:
    from vllm.forward_context import get_forward_context
    p("get_forward_context", True)
except Exception as e:
    p("get_forward_context", f"ERR {e!r}")
try:
    import glob
    import vllm as _v
    root = os.path.dirname(_v.__file__)
    hits = []
    for f in glob.glob(os.path.join(root, "**", "*.py"), recursive=True):
        try:
            s = open(f, errors="ignore").read()
        except Exception:
            continue
        if "use_direct_call" in s:
            hits.append(os.path.relpath(f, root))
    p("files_with_use_direct_call", hits[:10])
except Exception as e:
    p("backend_scan", f"ERR {e!r}")
try:
    from torch.utils.cpp_extension import load_inline, CUDA_HOME
    p("cpp_extension.CUDA_HOME", CUDA_HOME)
except Exception as e:
    p("cpp_extension", f"ERR {e!r}")
for k in ["TORCH_EXTENSIONS_DIR", "PYTHONPATH", "LD_PRELOAD", "VLLM_USE_V1",
          "IXFORMER_ENABLE_OVERLAP_COMM", "VLLM_PLUGINS"]:
    p(k, os.environ.get(k))
PY

  echo
  echo "== 5. 编译器 / JIT 工具链（容器内） =="
  docker exec "$CT" bash -lc 'for x in clang++ clang g++ gcc cc; do printf "%-8s " "$x"; command -v "$x" || echo -; done; clang++ --version 2>/dev/null | head -2; g++ --version 2>/dev/null | head -1; echo "--- /usr/local/corex/bin ---"; ls /usr/local/corex/bin 2>/dev/null | grep -iE "clang|cc|gcc|ixcc" | head -10' 2>&1
  docker exec "$CT" "$PREFIX/bin/python3" -c 'import sysconfig; print("CC=", sysconfig.get_config_var("CC")); print("EXT_SUFFIX=", sysconfig.get_config_var("EXT_SUFFIX"))' 2>&1
  docker exec "$CT" bash -lc 'ls -ld /opt/corex311 /opt/corex311-cpython-vllm 2>&1; du -sh /opt/corex311 2>/dev/null' 2>&1
  echo "--- JIT 目标目录可写性（只 test -w） ---"
  for d in /home/qch /home/qch/opt203 /home/qch/scripts /tmp; do
    docker exec "$CT" bash -lc "test -w '$d' && echo 'writable: $d' || echo 'NOT-writable: $d'" 2>&1
  done

  echo
  echo "== 6. 模型 config =="
  docker exec -i "$CT" "$PREFIX/bin/python3" - <<'PY' 2>&1
import json
path = "/home/hc/modules/Qwen3-32B-W8A8/config.json"
try:
    c = json.load(open(path))
    for k in ["model_type", "hidden_size", "num_hidden_layers", "num_attention_heads",
              "num_key_value_heads", "head_dim", "torch_dtype", "max_position_embeddings",
              "quantization_config"]:
        print(f"{k}: {c.get(k)}")
except Exception as e:
    print("config ERR", repr(e))
PY

  echo
  echo "== 7. bench harness 关键行 =="
  echo "--- cases_9.txt ---"
  cat "$BENCH/cases_9.txt" 2>&1
  echo "--- CLEAN_ENV（是否剥离 PYTHONPATH） ---"
  grep -nE 'CLEAN_ENV=|PYTHONPATH|-u LD_PRELOAD' "$BENCH/vllmBench_lite_base.sh" 2>/dev/null | head -6
  echo "--- 脚本 md5 ---"
  md5sum "$BENCH/vllmBench_lite_base.sh" "$BENCH/liblitehost.so" 2>&1
  echo "--- vllmBench 旧结果目录 ---"
  ls -lt "$BENCH/vllmBench" 2>/dev/null | head -8

  echo
  echo "== 8. 磁盘（容器视角） =="
  docker exec "$CT" bash -lc 'df -h / /home /dev/shm; echo; du -xsh /home/qch 2>/dev/null' 2>&1
  # ---- 命令结束 ----

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
