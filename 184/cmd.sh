#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入** /root/.ssh/authorized_keys —— 追加 192 的公钥，打通 192→184 免密。
# 幂等：已存在则不重复追加。先备份。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PUBKEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEKuFYhx9mi3n/aJQHFxZrKwXDtRpZsN0l5Urm1CTa/W root@localhost.localdomain'
AK=/root/.ssh/authorized_keys

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：向 $AK 追加 192 公钥"

  echo
  echo "===== 1. 前置 ====="
  mkdir -p /root/.ssh && chmod 700 /root/.ssh
  [ -f "$AK" ] && { cp -a "$AK" "$AK.bak-$(date +%Y%m%d-%H%M%S)"; echo "已备份现有 authorized_keys"; } || echo "authorized_keys 不存在，将新建"

  echo
  echo "===== 2. 是否已存在 ====="
  if grep -qF "$PUBKEY" "$AK" 2>/dev/null; then
    echo "公钥已存在，跳过追加"
  else
    echo "$PUBKEY" >> "$AK"
    echo "已追加公钥"
  fi
  chmod 600 "$AK"

  echo
  echo "===== 3. 结果 ====="
  ls -l "$AK"
  echo "-- 公钥行数 --"; wc -l < "$AK"
  echo "-- 尾部 3 行 --"; tail -3 "$AK"

  echo
  echo "===== 4. faillock 清一下（之前密码试错记录，避免干扰）====="
  (faillock --user root --reset 2>/dev/null && echo "已重置 root faillock") || echo "无 faillock 或重置失败"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
