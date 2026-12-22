#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读确认 dsv4_1 那套（V4.1 offload）脚本与源码是否支持 CPU MoE / V4.1。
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
  echo "### script: 132 只读确认 dsv4_1 (V4.1) 脚本/源码与 CPU MoE 支持"
  echo

  echo "== 1. dsv4_1 目录结构 =="
  ls -la /data/l00955465/dsv4_1 2>&1 | head -30

  echo
  echo "== 2. dsv4_1/vllm-ascend 版本 =="
  git -C /data/l00955465/dsv4_1/vllm-ascend log --oneline -3 2>&1 | head -5
  git -C /data/l00955465/dsv4_1/vllm-ascend branch --show-current 2>&1 | head -2

  echo
  echo "== 3. dsv4_1/vllm-ascend 中 deepseek_v41 / cpu_moe / expert_offload 支持 =="
  grep -rln "deepseek_v41\|DeepseekV41" /data/l00955465/dsv4_1/vllm-ascend/vllm_ascend 2>/dev/null | head -20
  echo "-- cpu_moe 相关 --"
  grep -rln "cpu_moe\|CpuMoe" /data/l00955465/dsv4_1/vllm-ascend/vllm_ascend 2>/dev/null | head -20
  echo "-- expert_offload 相关 --"
  grep -rln "expert_offload" /data/l00955465/dsv4_1/vllm-ascend/vllm_ascend 2>/dev/null | head -20

  echo
  echo "== 4. run_dsv41_offload.sh 全文（脱敏，1-250 行） =="
  grep -Ev 'PASS|passwd|password|TOKEN|token|SECRET|secret' /data/l00955465/dsv4_1/run_dsv41_offload.sh 2>/dev/null | head -250

  echo
  echo "== 5. dsv4_1/runtime、substitution 等子目录 =="
  ls -la /data/l00955465/dsv4_1/runtime /data/l00955465/dsv4_1/substitution 2>&1 | head -30

  echo
  echo "### 完成：dsv4_1 检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
