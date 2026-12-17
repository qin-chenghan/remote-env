#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。基于 G1 建 venv(+复制site-packages) + 探测 gcda 落点。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
GV=/opt/corex311-g1

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：建 G1 venv + gcda 落点探测"

  echo
  echo "===== 1. G1 产物确认 ====="
  docker exec "$CT" bash -lc '
    /opt/cpython-vllm/G1/bin/python3.11 -V
    ls -l /pgo/g1/obj/*.gcno 2>/dev/null | head -3
    echo "gcno count: $(find /pgo/g1/obj -name "*.gcno" 2>/dev/null | wc -l)"
    echo "gcda in obj now: $(find /pgo/g1/obj -name "*.gcda" 2>/dev/null | wc -l)"
  ' 2>&1 | head -10

  echo
  echo "===== 2. 建 G1 venv（复用 /opt/corex311 的 site-packages）====="
  docker exec "$CT" bash -lc "
    set -e
    if [ ! -d $GV ]; then
      /opt/cpython-vllm/G1/bin/python3.11 -m venv $GV
      cp -a /opt/corex311/lib/python3.11/site-packages/. $GV/lib/python3.11/site-packages/
      echo venv-ok
    else
      echo venv-already-exists
    fi
    $GV/bin/python -V
    env -u PYTHONPATH -u PYTHONHOME $GV/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -2
  " 2>&1 | tail -8

  echo
  echo "===== 3. gcda 落点小实验（G1 解释器跑一小段 python）====="
  docker exec "$CT" bash -lc '
    rm -rf /pgo/gcda_probe && mkdir -p /pgo/gcda_probe
    cd /pgo/gcda_probe
    GCOV_PREFIX=/pgo/gcda_probe/out GCOV_PREFIX_STRIP=0 /opt/cpython-vllm/G1/bin/python3.11 -c "x=0
for i in range(1000): x+=i
print(\"probe done\", x)" 2>&1 | tail -2
    echo "-- probe out 里 gcda 数 --"; find /pgo/gcda_probe/out -name "*.gcda" 2>/dev/null | wc -l
    find /pgo/gcda_probe/out -name "*.gcda" 2>/dev/null | head -5
    echo "-- /pgo/g1/obj 里 gcda 数 --"; find /pgo/g1/obj -name "*.gcda" 2>/dev/null | wc -l
    echo "-- 当前 cwd 下的 gcda --"; find /pgo/gcda_probe -maxdepth 3 -name "*.gcda" 2>/dev/null | head -3
  ' 2>&1 | head -20

  echo
  echo "===== 4. 确认没有 GCOV_PREFIX 时的落点（不设 env）====="
  docker exec "$CT" bash -lc '
    cd /pgo/gcda_probe
    /opt/cpython-vllm/G1/bin/python3.11 -c "y=sum(range(100))" 2>&1 | tail -1
    echo "-- /pgo/g1/obj gcda: $(find /pgo/g1/obj -name "*.gcda" 2>/dev/null | wc -l) --"
    find /pgo/g1/obj -name "*.gcda" 2>/dev/null | head -3
  ' 2>&1 | head -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
