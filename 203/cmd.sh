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
  echo "### 本轮只读：彻查环境是否真的消失（OS/内核/分区/目录时间线/天数栈）。全程不写。"

  echo
  echo "========== A. 系统基础 =========="
  echo "-- 当前 OS 与内核 --"
  cat /etc/os-release 2>/dev/null | head -4
  uname -a
  echo "-- 上次启动时间 --"
  uptime -s; who -b 2>/dev/null

  echo
  echo "-- 内核版本清单（是否换过内核）--"
  rpm -qa 2>/dev/null | grep -E '^kernel-(core|modules|default|headers)' | sort | head -20
  echo "-- 已安装内核在 /boot 的痕迹 --"
  ls -lt /boot 2>/dev/null | head -12

  echo
  echo "========== B. 分区与挂载（是否换盘/重装）=========="
  echo "-- 当前挂载 --"
  mount 2>/dev/null | grep -E ' / | /opt | /home | /data ' | head -10
  echo "-- blkid --"
  blkid 2>/dev/null | head -10
  echo "-- df --"
  df -hT 2>/dev/null | head -10
  echo "-- 文件系统创建/挂载时间 --"
  stat -c '%n  create/birth=%w  modify=%y' /opt /home /data / 2>/dev/null

  echo
  echo "========== C. /opt 时间线（找 corex 何时消失）=========="
  ls -la --time-style=full-iso /opt 2>/dev/null | head -30
  echo "-- 是否有 corex 残留（任何形式）--"
  find /opt -maxdepth 2 -iname '*corex*' -o -maxdepth 2 -iname '*iluvatar*' 2>/dev/null | head -10
  echo "-- 全盘 corex 相关（限深度，只看目录）--"
  find / -xdev -maxdepth 4 -iname '*corex*' -type d 2>/dev/null | head -10

  echo
  echo "========== D. 天数栈现状 =========="
  echo "-- /usr/local/corex --"
  ls -la --time-style=full-iso /usr/local/corex 2>/dev/null | head -10
  echo "-- ixsmi 还能用吗 --"
  /usr/local/corex/bin/ixsmi 2>/dev/null | head -8
  echo "-- 驱动模块 --"
  lsmod 2>/dev/null | grep -iE 'iluvatar|ix' | head -5
  echo "-- /dev/iluvatar* --"
  ls -l /dev/iluvatar* 2>/dev/null | head -6
  echo "-- launcher / 驱动 rpm --"
  rpm -qa 2>/dev/null | grep -iE 'corex|iluvatar|ix-|iluvatar' | head -10

  echo
  echo "========== E. venv 与 python 痕迹 =========="
  echo "-- 任何叫 corex311 / cpython-vllm 的目录 --"
  find / -xdev -maxdepth 4 -type d \( -name 'corex311*' -o -name '*cpython-vllm*' \) 2>/dev/null | head -10
  echo "-- /opt/python* --"
  ls -d /opt/python* 2>/dev/null | head
  echo "-- 历史 server.log 里记录的解释器路径 --"
  for L in /home/qch/scripts/litehost_perf/vllmBench/*/logs/server.log; do
    [ -f "$L" ] || continue
    echo "-- $L"
    head -1 "$L" 2>/dev/null
  done | head -20

  echo
  echo "========== F. shell 历史里的线索 =========="
  for h in /root/.bash_history /home/hc/.bash_history /home/qch/.bash_history; do
    [ -f "$h" ] || continue
    echo "-- $h (最后 40 条含 pip/corex/vllm/rm 的) --"
    grep -nE 'pip install|corex311|vllm|rm -rf|apt|yum|dnf|install' "$h" 2>/dev/null | tail -20
  done

  echo
  echo "========== G. 审计：近期谁动过 /opt =========="
  echo "-- /opt 下最近修改的文件（7 天内）--"
  find /opt -maxdepth 2 -mtime -7 2>/dev/null | head -15
  echo "-- /var/log 下 auth/sudo 记录（若有）--"
  ls -lt /var/log/secure* /var/log/auth.log* 2>/dev/null | head -3

  echo
  echo "========== H. 集群调度痕迹（是否被重建过节点）=========="
  ls -d /opt/clabagent /opt/nomad /opt/consul 2>/dev/null
  echo "-- hostname 与机器标识 --"
  hostname; cat /etc/machine-id 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
