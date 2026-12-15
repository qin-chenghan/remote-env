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
  echo "### 本轮只读：取 /home/qch/transfer/mimalloc调优项使能.md 全文，"
  echo "###           并列出 /home/qch/transfer 目录。不修改任何文件。"

  echo
  echo "== 1. transfer 目录 =="
  ls -la /home/qch/transfer 2>&1 || true

  echo
  echo "== 2. 目标文件 =="
  F='/home/qch/transfer/mimalloc调优项使能.md'
  if [ -f "$F" ]; then
    wc -lc "$F"
    echo "===== FILE BEGIN ====="
    cat "$F"
    echo "===== FILE END ====="
  else
    echo "文件不存在: $F"
    echo "-- 目录内同名前缀的文件 --"
    ls -la /home/qch/transfer/ 2>/dev/null | grep -i mimalloc || true
  fi
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
