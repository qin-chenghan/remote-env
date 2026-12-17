#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。用干净 env 复核 venv(/opt/corex311) 的 vllm 根与摘要；确认 base 9case 完成。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
R=/home/qch/scripts/litehost_perf/vllmBench/1216-base_20261216_171408

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：干净env复核 venv vllm 根 + base 结果"

  echo
  echo "===== 1. 干净 env 下 venv vllm 根与摘要 ====="
  docker exec "$CT" bash -lc '
    env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python - <<"PY"
import hashlib, importlib.util, pathlib, sys
spec = importlib.util.find_spec("vllm")
root = pathlib.Path(next(iter(spec.submodule_search_locations))).parent
print("vllm root:", root, "| python:", sys.version.split()[0])
for f in ["vllm/envs.py","vllm/v1/worker/gpu_model_runner.py",
          "vllm/v1/attention/backends/ilu_flash_attn.py",
          "vllm/config/compilation.py",
          "vllm/model_executor/layers/logits_processor.py",
          "vllm/v1/worker/gpu_input_batch.py","vllm/v1/utils.py",
          "vllm/v1/worker/block_table.py","vllm/v1/attention/backends/utils.py"]:
    p = root / f
    print(hashlib.sha256(p.read_bytes()).hexdigest()[:16], f)
PY
  ' 2>&1 | head -15

  echo
  echo "===== 2. base 9case 产物 ====="
  ls "$R"/bs8_*.json 2>/dev/null | wc -l
  ls -l "$R/summary.csv" "$R/host_summary/report.txt" 2>/dev/null
  echo "-- summary.csv --"
  cat "$R/summary.csv" 2>/dev/null | head -12
  echo "-- host report --"
  cat "$R/host_summary/report.txt" 2>/dev/null | head -30

  echo
  echo "===== 3. /home/qch/plugins 是否已解包(昨日 payload) ====="
  ls /home/qch/plugins 2>/dev/null | head
  ls /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py 2>/dev/null || echo "未解包或不存在"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
