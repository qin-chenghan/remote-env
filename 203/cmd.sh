#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：定位 z 今天 11:16 用的 vllm 环境 + 12-08 谁动了 /opt。"

  echo
  echo "== 1. z 今天的采集记录 =="
  ls -la --time-style=full-iso /home/z00992651/vllmBench/ 2>/dev/null | tail -10
  echo "-- 最新那轮的 config/server.log --"
  L=$(ls -dt /home/z00992651/vllmBench/*/ 2>/dev/null | head -1)
  echo "最新目录: $L"
  cat "$L/config.txt" 2>/dev/null | head -20
  echo "-- server.log 第一行（含 python 路径线索）--"
  head -3 "$L/logs/server.log" 2>/dev/null

  echo
  echo "== 2. z 的环境（他一定有个能跑的 python）=="
  ls -la --time-style=full-iso /home/z00992651/ 2>/dev/null | head -20
  echo "-- 他目录下的 venv/conda --"
  find /home/z00992651 -maxdepth 3 -type d \( -name '*venv*' -o -name '*conda*' -o -name '*corex*' -o -name 'bin' \) 2>/dev/null | head -15

  echo
  echo "== 3. 全盘再找一遍 vllm（放宽条件）=="
  find / -xdev -maxdepth 7 -type d -name 'vllm' 2>/dev/null | grep -v 'vllm_topdown' | head -10
  echo "-- 找 vllm 的可执行入口 --"
  find / -xdev -maxdepth 7 -type f -name 'vllm' -perm -u+x 2>/dev/null | head -10

  echo
  echo "== 4. 正在跑的 GPU 进程（谁在使用）=="
  /usr/local/corex/bin/ixsmi 2>/dev/null | head -20
  echo "-- 进程 --"
  ps -ef 2>/dev/null | grep -E 'vllm|api_server|python' | grep -v grep | head -10

  echo
  echo "== 5. /opt 在 12-08 的变更：查 secure 日志 =="
  echo "-- 12-08 当天的登录与 sudo --"
  zgrep -hE 'Dec  8' /var/log/secure* 2>/dev/null | grep -E 'session opened|sudo|COMMAND' | head -25

  echo
  echo "== 6. /opt 的 inode 层面信息（是否被 rename）=="
  ls -lai --time-style=full-iso /opt 2>/dev/null | head -25

  echo
  echo "== 7. 回收站/备份痕迹 =="
  ls -la /opt/.trash* /opt/*.bak /opt/*.old 2>/dev/null | head -5
  find /home/qch /home/z00992651 -maxdepth 3 -iname '*corex*' 2>/dev/null | head -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
