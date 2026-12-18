#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 的 Qwen3-8B-W8A8 下载状态（容器内日志/进程/目录）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：查 W8A8 下载状态"

  echo
  echo "===== 1. 宿主侧 ====="
  ls -la "$MODEL" 2>/dev/null | head -15
  du -sh "$MODEL" 2>/dev/null
  ls -la /tmp/dl_qwen3_8b_w8a8.log 2>/dev/null
  cat /tmp/dl_qwen3_8b_w8a8.log 2>/dev/null | tail -10
  df -h /home | tail -1

  echo
  echo "===== 2. 容器内日志/进程 ====="
  docker exec corex5-py311 bash -lc 'tail -30 /tmp/dl_qwen3_8b_w8a8.log 2>&1; echo ---; pgrep -af "snapshot_download|huggingface|python3 -" | grep -v pgrep | head -5 || echo "无下载进程"' 2>&1

  echo
  echo "===== 3. 容器内是否装了 huggingface_hub 且能走代理 ====="
  docker exec corex5-py311 bash -lc 'env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python3 -c "import huggingface_hub; print(huggingface_hub.__version__)" 2>&1; ls /home/qch/env/set_proxy.sh 2>&1' 2>&1

  echo
  echo "===== 4. 代理连通性 ====="
  docker exec corex5-py311 bash -lc 'source /home/qch/env/set_proxy.sh 2>/dev/null; curl -s -m 10 -o /dev/null -w "%{http_code}\n" https://huggingface.co 2>&1' 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
