#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 184 上找包含 32（鲲鹏 7270Z / 47.114.79.32）数据的总结文档。
#   范围：/home/qch、/home/huawei_ts_program 下的 md/txt/html，以及 docs/analysis 目录。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找包含 32 数据的总结文档"

  echo
  echo "== 1. /home/qch 下的 docs / analysis 目录 =="
  for d in /home/qch/docs /home/qch/analysis /home/qch/outputs /home/qch/corex-opt-data; do
    [ -d "$d" ] && { echo "-- $d --"; ls -la "$d" 2>/dev/null | head -25; }
  done

  echo
  echo "== 2. 含 32 特征词的文档（32 地址/7270Z/256 线程/192-255）=="
  find /home/qch /home/huawei_ts_program -maxdepth 5 -type f \( -name "*.md" -o -name "*.txt" -o -name "*.html" \) \
       -not -path "*/.git/*" -not -path "*/site-packages/*" -not -path "*/node_modules/*" \
       -not -path "*/vllm_topdown/*" 2>/dev/null \
    | xargs -r grep -liE "47\.114\.79\.32|7270Z|192-255|32 机|32上|32 上|32 hosts|host 32" 2>/dev/null | head -40

  echo
  echo "== 3. 含 绑核/cpubind/affinity 且含 32 线索的文档 =="
  find /home/qch /home/huawei_ts_program -maxdepth 5 -type f \( -name "*.md" -o -name "*.txt" \) \
       -not -path "*/.git/*" -not -path "*/site-packages/*" -not -path "*/vllm_topdown/*" 2>/dev/null \
    | xargs -r grep -liE "绑核|cpubind|CPU_RANGE|affinity" 2>/dev/null \
    | xargs -r grep -liE "32|7270|256" 2>/dev/null | head -30

  echo
  echo "== 4. 所有 md 文件清单（mtime 倒序，前 60）=="
  find /home/qch /home/huawei_ts_program -maxdepth 4 -type f -name "*.md" \
       -not -path "*/.git/*" -not -path "*/site-packages/*" -not -path "*/vllm_topdown/*" 2>/dev/null \
    | xargs -r ls -lt --time-style=+%Y-%m-%d 2>/dev/null | head -60

  echo
  echo "== 5. 184 笔记/文档里提到 32 对比的段落 =="
  for f in $(find /home/qch /home/huawei_ts_program -maxdepth 5 -type f -name "*.md" \
       -not -path "*/.git/*" -not -path "*/site-packages/*" -not -path "*/vllm_topdown/*" 2>/dev/null \
       | xargs -r grep -liE "47\.114\.79\.32|7270Z|192-255" 2>/dev/null | head -20); do
    echo "-- $f --"
    grep -nE "47\.114\.79\.32|7270Z|192-255|绑核|cpubind|affin" "$f" 2>/dev/null | head -6 | cut -c1-180
  done

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo; echo "### exit: $rc"; echo "### log: $OUT"; exit "$rc"
