#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。修 Qwen vLLM 冒烟的最后一环：
#   解包目录有 Python.h + pyconfig.h，pyconfig.h 里 #include "pyconfig-64.h"，
#   而 pyconfig-64.h 系统在 /usr/include/python3.11/（rpm 里没带）。
#   → 把它拷进 /home/qch 的解包 include 目录 → 验证 gcc → 重跑 Qwen 冒烟。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
INC_DIR=/home/qch/python3-devel-root/usr/include/python3.11

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：在 /home/qch 解包目录补齐 pyconfig-64.h，验证 gcc，重跑 Qwen 冒烟"
  echo

  echo "===== 1. pyconfig.h 与 pyconfig-64.h ====="
  grep -n 'pyconfig-64\|pyconfig' "$INC_DIR/pyconfig.h" 2>/dev/null | head -5
  ls -la "$INC_DIR/pyconfig.h" "$INC_DIR/Python.h" 2>&1
  ls -la /usr/include/python3.11/pyconfig-64.h 2>&1
  echo

  echo "===== 2. 拷 pyconfig-64.h 进 /home/qch include 目录 ====="
  cp -f /usr/include/python3.11/pyconfig-64.h "$INC_DIR/pyconfig-64.h" 2>&1
  echo "cp_rc=$?"
  ls -la "$INC_DIR/pyconfig-64.h" 2>&1
  echo

  echo "===== 3. 验证 gcc 编译 Python.h ====="
  cat > /home/qch/_pyh_test.c <<'EOF'
#include <Python.h>
int main(void) { return 0; }
EOF
  CPATH="$INC_DIR" gcc -c /home/qch/_pyh_test.c -o /home/qch/_pyh_test.o 2>&1 | tail -5
  echo "gcc_rc=$?"
  rm -f /home/qch/_pyh_test.c /home/qch/_pyh_test.o
  echo

  echo "===== 4. sitecustomize CPATH 确认 ====="
  "$VENV_VLLM/bin/python" -c 'import os; print("CPATH=", os.environ.get("CPATH"))'
  echo

  echo "===== 5. 重跑 Qwen3-0.6B 冒烟 ====="
  mkdir -p /home/qch/tmp
  cd /home/qch
  timeout 900 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp \
    "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen 2>&1 | tail -30
  echo "qwen_rc=${PIPESTATUS[0]}"
  echo
  echo "### 完成：补齐 pyconfig-64.h + Qwen 冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
