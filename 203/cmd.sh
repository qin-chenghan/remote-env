#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 203 PGO G1 构建完成（最多 600s），打印日志尾/产物/符号。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
PGO=/home/qch/pgo

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等 203 PGO G1 完成"
  echo

  echo "===== 1. 轮询 G1 DONE（最多 600s，每 15s） ====="
  for i in $(seq 1 40); do
    d=$($DOLD exec $CT bash -lc "grep -c 'G1 DONE' $PGO/pgo_g1_build.log 2>/dev/null || true" 2>/dev/null | tr -d ' ')
    if [ "${d:-0}" != "0" ]; then echo "G1 DONE (i=$i)"; break; fi
    sleep 15
  done

  echo
  echo "===== 2. 进程 ====="
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'make -j|pgo_g1' | grep -v grep | head -3" || echo "无进程"

  echo
  echo "===== 3. 构建日志 ====="
  $DOLD exec $CT bash -lc "tail -12 $PGO/pgo_g1_build.log 2>/dev/null"

  echo
  echo "===== 4. 产物与符号 ====="
  $DOLD exec $CT bash -lc "
    ls -la /home/qch/opt/cpython-vllm/G1/bin/python3.11 /home/qch/opt/cpython-vllm/G1/lib/libpython3.11.so.1.0 2>/dev/null || echo 'G1 未装好'
    if [ -x /home/qch/opt/cpython-vllm/G1/bin/python3.11 ]; then
      /home/qch/opt/cpython-vllm/G1/bin/python3.11 -V
      /home/qch/opt/cpython-vllm/G1/bin/python3.11 -c 'import sysconfig; print(\"CFLAGS_NODIST:\", sysconfig.get_config_var(\"PY_CFLAGS_NODIST\"))'
      nm -D /home/qch/opt/cpython-vllm/G1/lib/libpython3.11.so.1.0 | grep -E '_PyPGO_|__gcov_dump' | head
    fi
  " 2>&1 | tail -10

  echo
  echo "### 完成：203 PGO G1 等待结束"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
