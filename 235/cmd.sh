#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。建最终 PGO venv /home/qch/opt/corex311-cpython-vllm（V1 python + corex311 site-packages）
#       → 验证 vllm/torch → r14 安装（dry-run → install → check → verify）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
V=/home/qch/opt/corex311-cpython-vllm
BASE=/home/z00992651/opt/corex311
R14=/home/qch/plugins/r14/host-opt-pr-validation-20261106-r14

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：建最终 PGO venv + r14 安装"
  echo

  echo "===== 1. 建 PGO venv ====="
  docker exec $CT bash -lc "
    set -e
    unset PYTHONPATH PYTHONHOME
    if [ ! -d $V ]; then
      /home/qch/opt/cpython-vllm/V1/bin/python3.11 -m venv $V
      cp -a $BASE/lib/python3.11/site-packages/. $V/lib/python3.11/site-packages/
      echo venv-created
    else
      echo venv-exists
    fi
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import sys; print(sys.prefix, sys.version.split()[0]); print(sys.executable)'
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -1
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import sysconfig; print(\"CFLAGS_NODIST has profile-use:\", \"-fprofile-use\" in (sysconfig.get_config_var(\"PY_CFLAGS_NODIST\") or \"\"))'
  " 2>&1 | tail -8

  echo
  echo "===== 2. r14 安装（指向 PGO venv site-packages） ====="
  SP=$V/lib/python3.11/site-packages
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source $V/bin/activate
    cd $R14
    echo '-- dry-run --'
    python3 scripts/install.py --root $SP --dry-run 2>&1 | tail -4
    echo '-- install --'
    python3 scripts/install.py --root $SP 2>&1 | tail -15
    echo \"install_rc=\$?\"
    echo '-- check --'
    python3 scripts/install.py --root $SP --check 2>&1 | tail -3
    echo '-- verify --'
    python3 scripts/verify.py --root $SP 2>&1 | tail -8
  " 2>&1 | tail -40

  echo
  echo "===== 3. 产物确认 ====="
  ls -la "$SP"/vllm/v1/worker/host_opt.py "$SP"/vllm/_host_opt_native*.so "$SP"/vllm/_host_opt_meta_native*.so 2>/dev/null | head -5
  ls -la "$SP"/.host-opt-pr-backup 2>/dev/null | head -3

  echo
  echo "### 完成：PGO venv + r14"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
