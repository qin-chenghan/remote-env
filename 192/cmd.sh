#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在 /opt/corex311-cpython-vllm 正式装 r14 host_opt（打补丁+编 native）+ --check + verify。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
V=/opt/corex311-cpython-vllm
R14DIR=/home/qch/plugins/r14/host-opt-pr-validation-20261106-r14

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：r14 正式安装到 opt venv"

  echo
  echo "===== 1. 装前确认 ====="
  docker exec "$CT" bash -lc "ls $V/lib/python3.11/site-packages/vllm/v1/worker/host_opt.py 2>/dev/null && echo '已装(不应)' || echo '干净'"

  echo
  echo "===== 2. install.py --root（正式装：备份→打3补丁→编2 native）====="
  docker exec "$CT" bash -lc "
    cd $R14DIR
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python scripts/install.py --root $V/lib/python3.11/site-packages 2>&1 | tail -30
    echo \"install rc=\$?\"
  " 2>&1 | tail -35

  echo
  echo "===== 3. install.py --check ====="
  docker exec "$CT" bash -lc "
    cd $R14DIR
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python scripts/install.py --root $V/lib/python3.11/site-packages --check 2>&1 | tail -8
    echo \"check rc=\$?\"
  " 2>&1 | tail -10

  echo
  echo "===== 4. 建好 native 扩展 + host_opt 文件 ====="
  docker exec "$CT" bash -lc "
    ls -l $V/lib/python3.11/site-packages/vllm/_host_opt_native* $V/lib/python3.11/site-packages/vllm/_host_opt_meta_native* 2>/dev/null
    ls -l $V/lib/python3.11/site-packages/vllm/v1/worker/host_opt.py 2>/dev/null
    ls $V/lib/python3.11/site-packages/vllm/v1/worker/ | grep -E 'compact_greedy|sample_logits' | head
  " 2>&1 | head -15

  echo
  echo "===== 5. verify.py ====="
  docker exec "$CT" bash -lc "
    cd $R14DIR
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python scripts/verify.py --root $V/lib/python3.11/site-packages 2>&1 | tail -20
    echo \"verify rc=\$?\"
  " 2>&1 | tail -22
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
