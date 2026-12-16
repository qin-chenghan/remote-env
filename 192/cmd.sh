#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。gitcode 诊断 v3：禁止交互提示（GIT_TERMINAL_PROMPT=0），看清代理返回的 HTML。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

export GIT_TERMINAL_PROMPT=0
export GIT_ASKPASS=/bin/false
URL=https://gitcode.com/qinchenghan/vllm-dev.git

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：gitcode 诊断 v3（无交互提示）"

  echo
  echo "===== 1. 代理下 curl smart-http info/refs 内容 ====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    timeout 30 curl -sS --max-time 25 -o /tmp/ir.out -w 'http=%{http_code} size=%{size_download}\n' \
      "$URL/info/refs?service=git-upload-pack" 2>&1 | tail -2
    echo "-- 内容前 400 字节 --"
    head -c 400 /tmp/ir.out 2>/dev/null; echo
  ) 2>&1 | head -20

  echo
  echo "===== 2. 代理下 ls-remote（禁交互，30s）====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    timeout 30 git ls-remote "$URL" 2>&1 | head -5
    echo "rc=$?"
  )

  echo
  echo "===== 3. 代理下 curl 拉 raw 文件 ====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    timeout 25 curl -sS --max-time 20 -o /tmp/raw.out -w 'http=%{http_code} size=%{size_download} ctype=%{content_type}\n' \
      "https://gitcode.com/qinchenghan/vllm-dev/raw/feat/corex-qwen3-fusion/vllm/v1/worker/host_opt.py" 2>&1 | tail -2
    echo "-- 前 200 字节 --"; head -c 200 /tmp/raw.out 2>/dev/null; echo
  ) 2>&1 | head -15

  echo
  echo "===== 4. 代理下 archive tar.gz 内容头（看是不是真 gzip）====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    timeout 40 curl -sSL --max-time 35 -o /tmp/arch.bin -w 'http=%{http_code} size=%{size_download} ctype=%{content_type}\n' \
      "https://gitcode.com/qinchenghan/vllm-dev/archive/refs/heads/feat/corex-qwen3-fusion.tar.gz" 2>&1 | tail -2
    file /tmp/arch.bin 2>/dev/null; head -c 100 /tmp/arch.bin 2>/dev/null | strings | head -3
  ) 2>&1 | head -12

  echo
  echo "===== 5. base 进度 ====="
  tail -2 /home/qch/scripts/litehost_perf/base_run.log 2>/dev/null
  ls /home/qch/scripts/litehost_perf/vllmBench/1216-base_*/bs8_*.json 2>/dev/null | wc -l
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
