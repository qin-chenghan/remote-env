#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读/连通性**。测 203→192 scp 通道（sshpass 密码经 env；本机有无 sshpass）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
H192=141.61.11.192

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203->192 通道 + 工具"

  echo
  echo "===== 1. 工具 ====="
  echo "sshpass: $(command -v sshpass || echo 无)"
  echo "expect:  $(command -v expect || echo 无)"
  echo "scp:     $(command -v scp || echo 无)"
  echo "rsync:   $(command -v rsync || echo 无)"

  echo
  echo "===== 2. 连通性 192:22 ====="
  timeout 5 bash -c 'cat < /dev/null > /dev/tcp/141.61.11.192/22' 2>&1 && echo "192:22 可达" || echo "192:22 不可达"

  echo
  echo "===== 3. bundle 大小/校验 ====="
  du -sh /home/z30059427/corex5-py311-x86_64-20261105 2>/dev/null
  ls -l /home/z30059427/corex5-py311-x86_64-20261105/SHA256SUMS.txt 2>/dev/null

  echo
  echo "===== 4. 已有的 key（能否免密到192）====="
  ls ~/.ssh/id_* 2>/dev/null
  timeout 6 ssh -o BatchMode=yes -o StrictHostKeyChecking=no root@$H192 'echo 免密OK' 2>&1 | head -3
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
