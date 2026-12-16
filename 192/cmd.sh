#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看驱动解包结构（是不是 makeself/有无交互、kernel 源码、conf）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
EXT=/tmp/cx-drv-ext

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：驱动解包结构"

  echo
  echo "===== 1. bin / conf / kernel / corex 结构 ====="
  for d in bin conf kernel corex firmware; do
    echo "-- $d --"; ls -la "$EXT/$d" 2>/dev/null
  done

  echo
  echo "===== 2. .manifest / .corex_version ====="
  cat "$EXT/.corex_version" 2>/dev/null; echo
  cat "$EXT/.manifest" 2>/dev/null; echo

  echo
  echo "===== 3. corex-driver-installer 是什么（file / 是不是脚本）====="
  file "$EXT/corex-driver-installer" 2>/dev/null
  head -c 200 "$EXT/corex-driver-installer" 2>/dev/null | strings | head -5

  echo
  echo "===== 4. 安装器内嵌的交互提示字符串（提取 Y/N/license/prompt）====="
  strings "$EXT/corex-driver-installer" 2>/dev/null | grep -iE 'y/n|yes/no|accept|license|proceed|continue|\[Y|press|confirm|install\?|Do you' | head -25

  echo
  echo "===== 5. 打包器类型（makeself? 看 run 头部）====="
  head -c 3000 /home/qch/env/corex-driver-linux64-5.0.0_x86_64.run 2>/dev/null | strings | grep -iE 'makeself|MS_Printf|label=|script=' | head

  echo
  echo "===== 6. kernel 目录里的内核源码形态 ====="
  find "$EXT/kernel" -maxdepth 2 2>/dev/null | head -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
