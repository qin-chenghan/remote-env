#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。诊断 torch 提取是否卡住（进程/内存/swap/OOM/负载），不杀进程。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：诊断 torch 提取是否卡住"

  echo
  echo "===== 1. 进程（extract_case / python / docker exec） ====="
  pgrep -af 'extract_case' | head -5 || echo "宿主无 extract_case"
  docker exec corex5-py311 bash -lc "pgrep -af 'extract_case' | head -5" || echo "容器无 extract_case"
  echo "--- docker exec 残留 ---"
  pgrep -af 'docker exec' | head -5 || echo "无 docker exec"

  echo
  echo "===== 2. 内存 / swap / 负载 ====="
  free -g | head -3
  uptime
  echo "--- top RSS（宿主 + 容器共享内核，直接看宿主）---"
  ps -eo pid,rss,vsz,pcpu,etime,comm,args --sort=-rss 2>/dev/null | head -8 | cut -c1-160

  echo
  echo "===== 3. OOM 迹象 ====="
  dmesg 2>/dev/null | grep -iE 'oom|killed process|out of memory' | tail -5 || echo "(dmesg 无 OOM 记录)"
  echo "--- 进程状态（D 态=IO 等待）---"
  ps -eo pid,stat,rss,pcpu,etime,args 2>/dev/null | grep -E 'extract_case|python3' | grep -v grep | head -5 | cut -c1-140

  echo
  echo "===== 4. 目标 trace 文件 ====="
  R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
  ls -la --time-style=+%H:%M:%S $R/tp2-torch-base_*/bs8_in1_out2048/trace/*.gz 2>/dev/null | awk '{print $5, $6, $7}'
  echo "--- 容器内 /tmp 新文件（json.load 可能落临时） ---"
  docker exec corex5-py311 bash -lc "ls -la --time-style=+%H:%M:%S /tmp/*.json* 2>/dev/null | sort -k6 | tail -3" 2>/dev/null
  echo "--- 首页行数（trace 是单行还是多行） ---"
  f=$(ls $R/tp2-torch-base_*/bs8_in1_out2048/trace/rank0*.gz 2>/dev/null | head -1)
  echo "f=$f"
  if [ -n "$f" ]; then
    gzip -dc "$f" 2>/dev/null | head -c 300 | tr '\n' ' ' | cut -c1-300; echo
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
