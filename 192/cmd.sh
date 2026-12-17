#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(解包payload) + 只读核对 r14 dry-run**。不动 venv 正式内容。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
PLUGINS=/home/qch/plugins
R14=$PLUGINS/r14

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：解包 payload + r14 校验 + dry-run"

  echo
  echo "===== 1. 解包 plugins payload -> $PLUGINS ====="
  ls -l "$DIR/payload/plugins_payload.tgz" "$DIR/payload/r14.zip" 2>&1
  mkdir -p "$PLUGINS"
  tar xzf "$DIR/payload/plugins_payload.tgz" -C "$PLUGINS" 2>&1 | tail -2
  chmod -R a+rX "$PLUGINS"
  find "$PLUGINS" -maxdepth 2 -type d | sort

  echo
  echo "===== 2. 解压 r14 到 $R14 ====="
  rm -rf "$R14"; mkdir -p "$R14"
  unzip -q "$DIR/payload/r14.zip" -d "$R14" 2>&1 | tail -2
  ls "$R14" | head
  R14DIR="$R14/host-opt-pr-validation-20261106-r14"
  ls "$R14DIR" | head -20
  echo "-- SHA256SUMS 校验 --"
  (cd "$R14DIR" && sha256sum -c SHA256SUMS 2>&1 | tail -5)

  echo
  echo "===== 3. 干净 env 下核对 /opt/corex311 venv baseline ====="
  docker exec "$CT" bash -lc '
    env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python - <<"PY"
import hashlib, importlib.util, pathlib, sys
spec = importlib.util.find_spec("vllm")
root = pathlib.Path(next(iter(spec.submodule_search_locations))).parent
print("vllm root:", root, "| py:", sys.version.split()[0])
for f in ["vllm/envs.py","vllm/v1/worker/gpu_model_runner.py",
          "vllm/v1/attention/backends/ilu_flash_attn.py",
          "vllm/config/compilation.py",
          "vllm/model_executor/layers/logits_processor.py",
          "vllm/v1/worker/gpu_input_batch.py","vllm/v1/utils.py",
          "vllm/v1/worker/block_table.py","vllm/v1/attention/backends/utils.py"]:
    p = root / f
    print(("OK  " if p.is_file() else "MISS"), hashlib.sha256(p.read_bytes()).hexdigest()[:16] if p.is_file() else "-", f)
PY
  ' 2>&1 | head -20

  echo
  echo "===== 4. 期望摘要（r14 MANIFEST baseline/unpatched）====="
  echo "envs=24e2e0aff019ca4a gpu_model_runner=ff9f2df42976347b ilu_flash_attn=469e7198cfeb8113"
  echo "compilation=608629bb70d6f66f logits_processor=d6dfec7287020d58"
  echo "gpu_input_batch=3a628b06b9eeb43b utils=98e1c469fabacec7 block_table=b3a6649b968fba0b backends_utils=a18c61c2b5680cf3"

  echo
  echo "===== 5. r14 install.py --dry-run（干净 env，指向 /opt/corex311 venv）====="
  docker exec "$CT" bash -lc "
    cd $R14DIR
    env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python scripts/install.py \
      --root /opt/corex311/lib/python3.11/site-packages --dry-run 2>&1 | tail -30
    echo rc=\$?
  " 2>&1 | tail -35
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
