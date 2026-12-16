#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 203 的驱动装出来的用户态构成（跑推理到底需要哪些宿主文件）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：驱动装出的用户态构成"

  echo
  echo "===== 1. /usr/local/corex 与 corex-5.0.0 结构 ====="
  ls -ld /usr/local/corex /usr/local/corex-5.0.0 2>/dev/null
  echo "-- corex 指向 --"; readlink -f /usr/local/corex 2>/dev/null
  echo "-- corex-5.0.0 顶层 --"; ls -l /usr/local/corex-5.0.0 2>/dev/null
  echo "-- 各子目录大小 --"; du -sh /usr/local/corex-5.0.0/* 2>/dev/null | sort -h | tail -15

  echo
  echo "===== 2. lib64 内容（容器挂 /opt/corex-host 就指这里）====="
  ls -lh /usr/local/corex-5.0.0/lib64 2>/dev/null | head -30
  du -sh /usr/local/corex-5.0.0/lib64 2>/dev/null

  echo
  echo "===== 3. 内核模块 iluvatar.ko 位置 / 大小 ====="
  find /lib/modules/$(uname -r) -name 'iluvatar*.ko*' 2>/dev/null | xargs -r ls -lh 2>/dev/null
  echo "-- 当前加载 --"; lsmod 2>/dev/null | grep -iE 'iluvatar|itrfs|itr_peer'

  echo
  echo "===== 4. /dev/iluvatar* 与 ixsmi 实测 ====="
  ls -l /dev/iluvatar* 2>/dev/null | head
  /usr/local/corex/bin/ixsmi 2>&1 | grep -E 'BI-V|MiB' | head -8

  echo
  echo "===== 5. 驱动是否 registry 记录（便于判断装了啥）====="
  rpm -qa 2>/dev/null | grep -iE 'corex|iluvatar' | head
  dpkg -l 2>/dev/null | grep -iE 'corex|iluvatar' | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
