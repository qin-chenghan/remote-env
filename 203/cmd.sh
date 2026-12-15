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
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮只读：摸清 203 的 base 采集环境，为创建 final_base 脚本做准备。"

  echo
  echo "== 1. 架构与系统 =="
  uname -m; uname -r; cat /etc/os-release 2>/dev/null | head -3

  echo
  echo "== 2. /home/qch/scripts/litehost_perf 目录 =="
  ls -la /home/qch/scripts/litehost_perf 2>&1 | head -40

  echo
  echo "== 3. 现有的 bench 脚本 =="
  ls -la /home/qch/scripts/litehost_perf/*.sh 2>/dev/null | head -20

  echo
  echo "== 4. venv 情况 =="
  ls -d /opt/corex311* 2>/dev/null
  for p in /opt/corex311 /opt/corex311-cpython-vllm; do
    [ -x "$p/bin/python3" ] && echo "$p -> $($p/bin/python3 -V 2>&1)"
  done

  echo
  echo "== 5. 容器 =="
  docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>/dev/null | head -10

  echo
  echo "== 6. 显卡 =="
  which ixsmi 2>/dev/null || echo "无 ixsmi"
  ls /dev/iluvatar* 2>/dev/null | head -10

  echo
  echo "== 7. mimalloc 是否存在 =="
  find /home /opt /usr/local -maxdepth 6 -name 'libmimalloc.so*' 2>/dev/null | head -10

  echo
  echo "== 8. hugetext 是否存在 =="
  ls -d /home/*/hugetext* /home/qch/hugetext* 2>/dev/null | head -5

  echo
  echo "== 9. litehost toolkit 是否就绪 =="
  ls /home/qch/scripts/litehost_perf/{lhctl.py,bench_driver.py,liblitehost.so,analyze_litehost.py,procutil.py} 2>&1

  echo
  echo "== 10. NUMA 拓扑 =="
  lscpu 2>/dev/null | grep -iE 'numa|^CPU\(s\)' | head -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
