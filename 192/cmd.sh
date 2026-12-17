#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。建最终 PGO venv /opt/corex311-cpython-vllm + r14 host_opt 预检(dry-run)。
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
  echo "### 写入：建最终 PGO venv /opt/corex311-cpython-vllm + r14 dry-run"

  echo
  echo "===== 1. V1 解释器确认 ====="
  docker exec "$CT" bash -lc '
    /opt/cpython-vllm/V1/bin/python3.11 -V
    /opt/cpython-vllm/V1/bin/python3.11 -c "import sysconfig; print(sysconfig.get_config_var(\"PY_CFLAGS_NODIST\")[-120:])"
  ' 2>&1 | tail -3

  echo
  echo "===== 2. 建 opt venv（/opt/corex311-cpython-vllm，复用 /opt/corex311 的 site-packages）====="
  docker exec "$CT" bash -lc "
    set -e
    if [ ! -d $V ]; then
      /opt/cpython-vllm/V1/bin/python3.11 -m venv $V
      cp -a /opt/corex311/lib/python3.11/site-packages/. $V/lib/python3.11/site-packages/
      echo venv-created
    else
      echo venv-exists
    fi
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import sys; print(sys.prefix, sys.version.split()[0])'
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -1
  " 2>&1 | tail -6

  echo
  echo "===== 3. r14 dry-run（指向 opt venv site-packages）====="
  docker exec "$CT" bash -lc "
    cd $R14DIR
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python scripts/install.py \
      --root $V/lib/python3.11/site-packages --dry-run 2>&1 | tail -20
    echo \"dry-run rc=\$?\"
  " 2>&1 | tail -25
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
