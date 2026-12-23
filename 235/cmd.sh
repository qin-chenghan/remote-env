#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。探测 235 硬件 / 容器 / 已有 vllmBench 与 litehost_perf 残留 / 基线数据。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 环境与已有工具/数据探测"
  echo

  echo "===== 1. 系统与 CPU ====="
  cat /etc/os-release 2>/dev/null | head -4
  uname -a
  lscpu | grep -E "Model name|Socket|Core|Thread|NUMA|L3|CPU\(s\):" | head -12
  echo "-- NUMA 节点 --"
  numactl --hardware 2>/dev/null | head -8 || cat /sys/devices/system/node/node*/cpulist 2>/dev/null | head -8
  echo "-- 内存 --"
  free -g | head -3
  echo "-- 磁盘 --"
  df -h /home /data / 2>/dev/null | head -6
  echo "-- 主频/boost --"
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || echo n/a)"
  for c in 0 64 192; do
    f=/sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq
    [ -r "$f" ] && echo "cpu$c cur=$(cat $f) max=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null)"
  done

  echo
  echo "===== 2. GPU / 驱动 ====="
  which ixsmi 2>/dev/null || echo "ixsmi 不在 PATH"
  ixsmi 2>&1 | head -30 || echo "ixsmi 执行失败"
  ls /dev/ix* /dev/iluvatar* 2>/dev/null | head -10

  echo
  echo "===== 3. 容器 ====="
  docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -20 || echo "docker 不可用"
  echo "-- corex5-v0.23.0 详情 --"
  docker inspect corex5-v0.23.0 --format '{{.State.Status}} {{.Config.Image}}' 2>&1 | head -3
  docker exec corex5-v0.23.0 bash -lc 'python3 -V; ls /opt 2>/dev/null | head -20' 2>&1 | head -20

  echo
  echo "===== 4. 已有工具残留 ====="
  echo "-- /home/qch 目录 --"
  ls -la /home/qch 2>/dev/null | head -30
  echo "-- /home/qch/scripts --"
  ls -la /home/qch/scripts 2>/dev/null | head -20
  echo "-- litehost_perf --"
  ls -la /home/qch/scripts/litehost_perf 2>/dev/null | head -40
  echo "-- vllmBench 相关目录 --"
  find /home/qch -maxdepth 3 -type d \( -name "*vllmBench*" -o -name "*litehost*" -o -name "*bench*" \) 2>/dev/null | head -20
  echo "-- vllmBench 脚本 --"
  find /home/qch -maxdepth 4 -name "vllmBench*.sh" 2>/dev/null | head -20
  echo "-- 插件目录 --"
  ls -la /home/qch/plugins 2>/dev/null | head -20

  echo
  echo "===== 5. 已有基线数据 ====="
  find /home/qch -maxdepth 4 -name "summary.csv" -o -name "*.report.txt" 2>/dev/null | head -20
  echo "-- vllmBench 结果目录 --"
  find /home/qch -maxdepth 3 -type d -name "*final*" 2>/dev/null | head -20
  echo "-- 模型路径 --"
  ls -d /home/model/* /home/models/* 2>/dev/null | head -20
  echo "-- 权重目录列表 --"
  ls -la /home/model /home/models 2>/dev/null | head -30

  echo
  echo "===== 6. 端口与运行进程 ====="
  ss -lntp 2>/dev/null | head -10 || netstat -lntp 2>/dev/null | head -10
  pgrep -af "vllm|bench" 2>/dev/null | head -10 || echo "无 vllm/bench 进程"

  echo
  echo "### 完成：235 探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
