#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。装 x86 liblitehost.so → 单 case(128/128) 冒烟运行 base 脚本。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
CT=corex5-py311
L=$D/smoke_base.log
CASES=$D/cases_smoke.txt

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：装 x86 so + 单 case 冒烟"

  echo
  echo "===== 1. 装 x86 liblitehost.so ====="
  cp -f /home/qch/env/liblitehost.so "$D/liblitehost.so"
  chmod +x "$D/liblitehost.so"
  file "$D/liblitehost.so"
  md5sum "$D/liblitehost.so" /home/qch/env/liblitehost.so

  echo
  echo "===== 2. 准备单 case 文件 ====="
  echo "128 128" > "$CASES"
  cat "$CASES"

  echo
  echo "===== 3. 后台启动单 case 冒烟（容器内，base 脚本）====="
  TID="smoke-base_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TID"
  : > "$L"
  docker exec -d "$CT" bash -lc "cd $D && TEST_ID=$TID CASES_FILE=$CASES CASE_INTERVAL=10 bash ./vllmBench_lite_base.sh > $L 2>&1"
  sleep 8
  echo "-- 容器内进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -5"
  echo "-- 日志头 --"
  tail -15 "$L" 2>/dev/null

  echo
  echo "===== 4. 查询方式 ====="
  echo "进度: tail -f $L"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
