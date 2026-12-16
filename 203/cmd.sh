#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 203 上驱动/toolkit 安装包与已装用户态，供判断 192 该从哪拿。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：驱动/toolkit 来源核对"

  echo
  echo "===== 1. /home/qch/transfer 下的 run/deb/rpm 安装包 ====="
  find /home/qch/transfer -maxdepth 2 -type f \( -iname '*.run' -o -iname '*.deb' -o -iname '*.rpm' \) 2>/dev/null | xargs -r ls -lh 2>/dev/null | head -40

  echo
  echo "===== 2. 全盘找 corex 安装包（限深度）====="
  find /home /root /opt /tmp -maxdepth 4 -type f \( -iname 'corex-*installer*' -o -iname 'corex-toolkit*' -o -iname 'corex-driver*' \) 2>/dev/null | head -20

  echo
  echo "===== 3. 已装 corex 用户态 ====="
  ls -d /usr/local/corex* 2>/dev/null
  echo "-- corex 版本目录大小 --"
  du -sh /usr/local/corex-5.0.0 /usr/local/corex 2>/dev/null

  echo
  echo "===== 4. 驱动 .run 是否就位 ====="
  ls -lh /home/qch/transfer/corex-driver-linux64-5.0.0_x86_64.run 2>/dev/null

  echo
  echo "===== 5. ixsys / ixsmi 二进制位置 ====="
  which ixsmi ixsys 2>/dev/null; ls -l /usr/local/corex/bin/ixsmi /usr/local/corex/bin/ixsys 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
