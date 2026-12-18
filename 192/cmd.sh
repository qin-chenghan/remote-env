#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。核对 192 的 litehost toolkit 版本一致性（lh_common VERSION vs build.json version/sha vs liblitehost.so）+ TP2 脚本依赖，同时看下载进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
MODEL=/home/models/qwen3-8b-w8a8
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：toolkit 版本一致性 + TP2 脚本依赖 + 下载进度"

  echo
  echo "===== 1. toolkit 版本一致性 ====="
  echo "lh_common VERSION: $(grep -oE "VERSION='[^']+'" $D/lh_common.py)"
  echo "build.json:"
  python3 -c "
import json
b=json.load(open('$D/liblitehost.build.json'))
print('  version=', b.get('version'))
print('  library_sha256=', b.get('library_sha256'))
" 2>&1
  echo "liblitehost.so sha256: $(sha256sum $D/liblitehost.so | cut -d' ' -f1)"
  echo "liblitehost.so 架构: $(file $D/liblitehost.so | cut -c1-120)"
  echo "--- 所有 toolkit 文件 ---"
  ls -la $D/lhctl.py $D/lh_common.py $D/lh_runtime.py $D/analyze_litehost.py $D/bench_driver.py $D/light_host_worker.py $D/procutil.py $D/liblitehost.so $D/liblitehost.build.json 2>&1

  echo
  echo "===== 2. lhctl.py 是否支持 ranks ====="
  grep -n "def init_session" $D/lhctl.py
  grep -n "ranks" $D/analyze_litehost.py | head -2

  echo
  echo "===== 3. TP2 脚本 ====="
  ls -la $D/vllmBench_lite_final_base_tp2.sh $D/vllmBench_lite_final_opt_tp2.sh 2>&1
  grep -n "MODEL_PATH=\|quantization\|GPU_LIST=\|GPUS_PER_INSTANCE=\|--ranks" $D/vllmBench_lite_final_base_tp2.sh | head -6

  echo
  echo "===== 4. 下载进度 ====="
  du -sh $MODEL 2>/dev/null
  stat -c %s $MODEL/model.safetensors 2>/dev/null
  pgrep -af dl_ms | grep -v pgrep | head -2 || echo "下载进程已结束"
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
  df -h /home | tail -1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
