#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 状态：模型下载进度、GPU/端口、脚本与 toolkit、磁盘。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
MODEL=/home/models/qwen3-8b-w8a8
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 状态"

  echo
  echo "===== 1. 模型下载 ====="
  du -sh "$MODEL" 2>/dev/null
  ls -la "$MODEL" 2>/dev/null
  echo "--- 日志尾 ---"
  tail -4 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -3
  echo "--- 进程 ---"
  pgrep -af 'dl_ms|curl.*modelscope' | grep -v pgrep | head -3 || echo "无下载进程"
  df -h /home | tail -1

  echo
  echo "===== 2. 脚本与 toolkit ====="
  ls -la "$D"/vllmBench_lite_final_*_tp2.sh 2>/dev/null
  grep -n "MODEL_PATH=\|quantization\|GPU_LIST=\|GPUS_PER_INSTANCE=" "$D/vllmBench_lite_final_base_tp2.sh" 2>/dev/null | head -5
  echo "--- lhctl ranks 支持 ---"
  grep -n "def init_session" "$D/lhctl.py" 2>/dev/null | head -2
  grep -n "ranks" "$D/analyze_litehost.py" 2>/dev/null | head -2
  echo "--- 旧脚本/数据 ---"
  ls -la "$D"/vllmBench_lite_final_*.sh 2>/dev/null | grep -v tp2 | head -5
  du -sh "$D/vllmBench-final"/* "$D/vllmBench-tp2"/* 2>/dev/null

  echo
  echo "===== 3. GPU/端口/进程 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server|bench serve|ixsys' | grep -v pgrep | head -4 || echo "无采集进程"
  free -g | head -2
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
