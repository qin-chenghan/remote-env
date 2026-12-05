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
  echo "### 本轮只读：host + 容器环境检查。不启服务、不写文件、不装包、不删。"
  set +x

  echo
  echo "== 0. 身份 / OS / CPU / 内存 =="
  id
  uname -a
  ( . /etc/os-release 2>/dev/null && echo "os: $PRETTY_NAME" ) || true
  echo "cpus: $(nproc)"
  free -g | sed -n '1,2p'
  uptime
  echo "--- cpu numa ---"
  lscpu 2>/dev/null | grep -E 'Model name|Socket|Core|Thread|NUMA node' | head -10
  for f in /sys/devices/system/node/node*/cpulist; do echo "$(basename "$(dirname "$f")"): $(cat "$f")"; done 2>/dev/null

  echo
  echo "== 1. GPU / 驱动 =="
  ls -l /dev/iluvatar* 2>&1 | head -10
  lsmod 2>/dev/null | grep -i iluvatar || echo "（lsmod 无 iluvatar）"
  echo "iluvatar version: $(cat /sys/module/iluvatar/version 2>/dev/null || echo unknown)"
  echo "itr_multi_compute_engine: $(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"
  if [[ -x /usr/local/corex/bin/ixsmi ]]; then
    echo "--- ixsmi -L ---"
    /usr/local/corex/bin/ixsmi -L 2>&1 | head -10
    echo "--- ixsmi query ---"
    /usr/local/corex/bin/ixsmi --query-gpu=index,name,memory.total,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -8
    echo "--- ixsmi -q（前 25 行） ---"
    /usr/local/corex/bin/ixsmi -q 2>&1 | head -25
  else
    echo "缺 /usr/local/corex/bin/ixsmi"
  fi
  echo "--- PCI / NUMA ---"
  lspci -Dnn 2>/dev/null | grep -i -E 'iluvatar|accelerators' | head -10
  for b in $(lspci -Dnn 2>/dev/null | awk '/[Ii]luvatar/{print $1}'); do
    echo "$b numa_node=$(cat "/sys/bus/pci/devices/$b/numa_node" 2>/dev/null || echo '?')"
  done

  echo
  echo "== 2. 进程 / 端口 / 负载 =="
  if command -v ss >/dev/null 2>&1; then
    ss -ltnp 2>/dev/null | grep -E '(:8848[[:space:]]|:8848$)' || echo "8848 未监听"
  else
    netstat -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听（netstat）"
  fi
  pgrep -af '[v]llm.entrypoints' | head -5 || echo "（无 vLLM）"
  pgrep -af '[/]usr/local/corex/bin/ixsys' | head -5 || echo "（无 ixsys）"
  pgrep -af '[d]river.sh|[v]llmBench|[l]hctl|[b]ench_driver' | head -5 || echo "（无采集残留）"
  who
  ps -eo user,pid,pcpu,pmem,etime,comm --sort=-pcpu 2>/dev/null | head -12

  echo
  echo "== 3. docker / 容器 =="
  docker version --format 'client {{.Client.Version}} server {{.Server.Version}}' 2>&1
  docker info --format 'root={{.DockerRootDir}} images={{.Images}} containers={{.Containers}} running={{.ContainersRunning}}' 2>&1
  docker ps -a --format '{{.Names}}\t{{.Status}}\t{{.Image}}' 2>&1 | head -10
  docker inspect "$CT" --format 'status={{.State.Status}} image={{.Config.Image}} started={{.State.StartedAt}}' 2>&1
  echo "--- mounts ---"
  docker inspect "$CT" --format '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}}{{println}}{{end}}' 2>&1 | head -20
  echo "--- 容器内看到的路径 ---"
  docker exec "$CT" bash -lc "ls -l $MODEL/config.json; ls -l $BENCH/lhctl.py; df -h /home | tail -1; df -h /dev/shm | tail -1" 2>&1

  echo
  echo "== 4. 容器 env（污染面） =="
  docker exec "$CT" bash -lc 'id; echo "python=$(command -v python3)"; env | grep -E "^(PYTHONPATH|PYTHONHOME|LD_PRELOAD|LD_LIBRARY_PATH|TORCH_EXTENSIONS_DIR|TORCH_CUDA_ARCH_LIST|VLLM_|IXFORMER_|UMD_)" | sort' 2>&1

  echo
  echo "== 5. venv / 版本 / 插件链路（容器内 Python） =="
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
          "IXFORMER_ENABLE_OVERLAP_COMM", "HUGETEXT_LIBS"]:
    p(k, os.environ.get(k))
PY

  echo
  echo "== 6. 编译器 / JIT 工具链（容器内） =="
  docker exec "$CT" bash -lc 'for x in clang++ clang g++ gcc cc; do printf "%-8s " "$x"; command -v "$x" || echo -; done; clang++ --version 2>/dev/null | head -2; g++ --version 2>/dev/null | head -1; echo "--- /usr/local/corex/bin ---"; ls /usr/local/corex/bin 2>/dev/null | grep -iE "clang|cc|gcc" | head -10' 2>&1
  docker exec "$CT" "$PREFIX/bin/python3" -c 'import sysconfig; print("CC=", sysconfig.get_config_var("CC")); print("EXT_SUFFIX=", sysconfig.get_config_var("EXT_SUFFIX"))' 2>&1
  echo "--- venv 路径与是否 PGO ---"
  docker exec "$CT" bash -lc 'ls -ld /opt/corex311 /opt/corex311-cpython-vllm 2>&1; du -sh /opt/corex311 2>/dev/null' 2>&1

  echo
  echo "== 7. 模型 =="
  ls -l "$MODEL" 2>&1 | head -20
  du -sh "$MODEL" 2>&1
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
  echo "== 8. bench harness / 脚本默认值 =="
  ls -l "$BENCH" 2>&1 | head -40
  for f in procutil.py lhctl.py bench_driver.py light_host_worker.py analyze_litehost.py liblitehost.so vllmBench_lite_base.sh run_1125_203.sh; do
    if [[ -e "$BENCH/$f" ]]; then echo "OK   $f"; else echo "MISS $f"; fi
  done
  file -b "$BENCH/liblitehost.so" 2>/dev/null | cut -d, -f1-3
  echo "--- 关键默认值 ---"
  grep -nE 'CASES_FILE|HOST_MEASURE|^PREFIX=|^MODEL_PATH=|^CPU_RANGE=|COMPILATION_CONFIG(_EXTRA)?=|^HOST_PATH=|^MIMALLOC=' "$BENCH/vllmBench_lite_base.sh" 2>/dev/null | head -20
  echo "--- 是否已存在插件目录 ---"
  ls -d /home/qch/opt_plugins /home/qch/1201analysis/prefill_fuse /home/qch/1204analysis/qkkv 2>/dev/null || echo "（无插件目录）"

  echo
  echo "== 9. 磁盘 / 可写 =="
  df -h / /home /tmp 2>&1
  df -i /home 2>&1 | tail -1
  du -xsh /home/qch 2>/dev/null
  for d in /home/qch /home/qch/scripts /tmp; do
    if [[ -w "$d" ]]; then echo "writable: $d"; else echo "NOT-writable: $d"; fi
  done

  echo
  echo "== 10. 结论速览 =="
  echo "（人工看上面的 GPU 空闲、/home 空间、插件 entry point、clang++、ixformer 算子是否存在）"
  # ---- 命令结束 ----

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
