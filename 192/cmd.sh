#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(仅 192 本机 ~/.ssh)**。生成 192→184 用的密钥，并输出公钥供贴到 184。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

KEY=$HOME/.ssh/id_ed25519

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：生成 192 root 密钥（用于连 184）"

  echo
  echo "===== 1. 现有密钥 ====="
  ls -l ~/.ssh/id_* 2>/dev/null || echo "无现有密钥"

  echo
  echo "===== 2. 生成 ed25519（若不存在）====="
  if [ ! -f "$KEY" ]; then
    mkdir -p ~/.ssh && chmod 700 ~/.ssh
    ssh-keygen -t ed25519 -N '' -C "root@192-to-184" -f "$KEY" >/dev/null 2>&1 && echo "已生成 $KEY" || echo "生成失败"
  else
    echo "已存在 $KEY，复用"
  fi
  ls -l "$KEY" "$KEY.pub" 2>&1

  echo
  echo "===== 3. 公钥内容（贴到 184 的 authorized_keys）====="
  echo '---BEGIN PUBKEY---'
  cat "$KEY.pub" 2>/dev/null
  echo '---END PUBKEY---'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
