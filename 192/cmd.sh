#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 192 venv 的 vllm baseline 摘要是否匹配 r14 MANIFEST（决定 install.py 能否直接跑）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 venv vllm baseline 摘要 vs r14 MANIFEST"

  echo
  echo "===== 1. 192 venv 文件摘要 ====="
  docker exec "$CT" bash -lc '
    PY=/opt/corex311/bin/python
    $PY - <<"PY"
import hashlib, importlib.util, pathlib
spec = importlib.util.find_spec("vllm")
root = pathlib.Path(next(iter(spec.submodule_search_locations))).parent
print("root:", root)
files = [
 "vllm/envs.py","vllm/v1/worker/gpu_model_runner.py",
 "vllm/v1/attention/backends/ilu_flash_attn.py",
 "vllm/config/compilation.py",
 "vllm/model_executor/layers/logits_processor.py",
 "vllm/v1/worker/gpu_input_batch.py","vllm/v1/utils.py",
 "vllm/v1/worker/block_table.py","vllm/v1/attention/backends/utils.py",
]
for f in files:
    p = root / f
    print(("OK  " if p.is_file() else "MISS"), hashlib.sha256(p.read_bytes()).hexdigest()[:16] if p.is_file() else "-", f)
PY
  ' 2>&1 | head -30

  echo
  echo "===== 2. 期望（r14 MANIFEST baseline + unpatched）====="
  echo "envs=24e2e0aff019ca4a gpu_model_runner=ff9f2df42976347b ilu_flash_attn=469e7198cfeb8113"
  echo "compilation=608629bb70d6f66f logits_processor=d6dfec7287020d58"
  echo "gpu_input_batch=3a628b06b9eeb43b utils=98e1c469fabacec7 block_table=b3a6649b968fba0b backends_utils=a18c61c2b5680cf3"

  echo
  echo "===== 3. 192 上是否已装 host_opt 相关（应无）====="
  docker exec "$CT" bash -lc 'ls /opt/corex311/lib/python3.11/site-packages/vllm/v1/worker/host_opt.py 2>/dev/null || echo "无 host_opt.py(干净)"'

  echo
  echo "===== 4. base 9case 进度 ====="
  tail -3 /home/qch/scripts/litehost_perf/base_run.log 2>/dev/null
  ls /home/qch/scripts/litehost_perf/vllmBench/1216-base_*/bs8_*.json 2>/dev/null | wc -l
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
