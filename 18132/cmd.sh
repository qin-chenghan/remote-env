#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。18132 最大 bs 测：先 BERT（seq128/256/512，预估 max_bs
#   2918/1459/729，二分 + 极限点 30 次吞吐），再 Qwen3-0.6B 128/128（KV 不动点，预估 ~1408）。
#   都在 /home/qch 下输出；纯 venv，不经 docker；不装包。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：BERT maxbs + Qwen maxbs 128/128（18132 /home/qch）"
  echo

  echo "===== 0. 前置 ====="
  nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader | head -2
  nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader | head -5 || true
  echo "venv-vllm: $(/home/qch/venv-vllm/bin/python -c 'import torch; print(torch.__version__, torch.cuda.is_available())' 2>&1 | tail -1)"
  df -h /home | tail -1
  echo

  echo "===== 1. BERT 最大 bs（seq128/256/512）====="
  timeout 3600 bash "$DIR/scripts/bert_maxbs.sh" 2>&1
  echo "bert_maxbs_rc=$?"
  echo "-- edges --"
  cat /home/qch/bert_maxbs/edges.txt 2>/dev/null
  echo "-- 极限点吞吐 --"
  for f in /home/qch/bert_maxbs/probe_seq*_i30.json; do [[ -f "$f" ]] && tail -1 "$f"; done 2>/dev/null
  echo

  echo "===== 2. Qwen3-0.6B 128/128 最大并发（KV 不动点）====="
  timeout 3600 env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" 2>&1
  echo "qwen_maxbs_rc=$?"
  echo "-- final json --"
  ls -la /home/qch/qwen_maxbs/results/ 2>/dev/null | tail -6
  echo

  echo "### 完成：BERT + Qwen maxbs"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
