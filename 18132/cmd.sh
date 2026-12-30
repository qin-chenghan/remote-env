#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查 pip install vllm==0.23.0 是真在动还是卡住了：
#   pip 进程 CPU/etime、/proc 读写增长、venv site-packages 大小、pip 临时目录/缓存增长、网络连接。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
INST_LOG=/home/qch/venv_install.log

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：pip 安装是卡住还是在动"
  echo

  echo "===== 1. 进程 ====="
  ps -eo pid,etime,pcpu,pmem,stat,args | grep -E 'pip|_venv_setup|collector' | grep -v grep | head -15
  echo

  echo "===== 2. /proc io 与 CPU 5 秒增量 ====="
  for p in $(pgrep -f 'pip|_venv_setup_18132' | head -5); do
    echo "-- pid $p: $(tr '\0' ' ' < /proc/$p/cmdline | cut -c1-120)"
    cat /proc/$p/io 2>/dev/null | grep -E 'read_bytes|write_bytes' || true
  done
  echo "-- 5 秒后 --"
  sleep 5
  for p in $(pgrep -f 'pip|_venv_setup_18132' | head -5); do
    echo "-- pid $p"
    cat /proc/$p/io 2>/dev/null | grep -E 'read_bytes|write_bytes' || true
  done
  echo

  echo "===== 3. 目录大小与增长 ====="
  a=$(du -sm "$VENV_VLLM" 2>/dev/null | cut -f1); echo "venv-vllm ${a}MB"
  b=$(du -sm /root/.cache/pip 2>/dev/null | cut -f1); echo "pip cache ${b}MB"
  ls -la /tmp/ 2>/dev/null | grep -iE 'pip-|tmpxyz|tmp[0-9a-z]+' | head -10
  echo "-- /tmp 下 pip 临时目录（若有）--"
  for d in /tmp/pip-* /tmp/pip_unpack-* /tmp/tmp*; do
    [[ -d "$d" ]] && echo "$d $(du -sm "$d" 2>/dev/null | cut -f1)MB"
  done 2>/dev/null | head -10
  sleep 5
  a2=$(du -sm "$VENV_VLLM" 2>/dev/null | cut -f1); echo "venv-vllm 5s后 ${a2}MB (delta $((a2 - a))MB)"
  echo

  echo "===== 4. 网络连接 ====="
  (command -v ss >/dev/null && ss -tnp 2>/dev/null | head -15) || (command -v netstat >/dev/null && netstat -tnp 2>/dev/null | head -10) || echo "(无 ss/netstat)"
  echo

  echo "===== 5. venv_install.log 全文 ====="
  cat "$INST_LOG" 2>/dev/null | tail -60
  echo
  echo "done文件: $(cat /home/qch/venv_install.done 2>/dev/null || echo '(无)')"
  echo
  echo "### 完成：pip 状态诊断"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
