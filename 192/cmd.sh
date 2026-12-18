#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看下载为何重置（curl 日志 + Range 支持测试）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：下载重置原因"

  echo
  echo "===== 1. dl 日志尾部（去掉进度条） ====="
  tail -80 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | grep -vE "^ *[0-9]+ [0-9.]+[MG] " | tail -30

  echo
  echo "===== 2. 当前文件大小 / 进程 ====="
  stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null
  pgrep -af 'dl_ms|curl' | grep -v pgrep | head -4

  echo
  echo "===== 3. 测试 Range 支持（代理下，Range: bytes=1000000000-1000000100） ====="
  source /home/qch/env/set_proxy.sh 2>/dev/null
  URL="https://www.modelscope.cn/api/v1/models/RedHatAI/Qwen3-8B-W8A8-INT8/repo?Revision=master&FilePath=model.safetensors"
  curl -sL -m 30 -o /dev/null -w "http=%{http_code} size=%{size_download} content_range=%header{content-range}\n" -r 1000000000-1000000100 "$URL" 2>&1
  echo "--- 不带 Range ---"
  curl -sL -m 15 -o /dev/null -w "http=%{http_code} size=%{size_download}\n" --max-filesize 1 "$URL" 2>&1 | head -2

  echo
  echo "===== 4. 是否有 aria2c/wget ====="
  which aria2c wget 2>/dev/null
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
