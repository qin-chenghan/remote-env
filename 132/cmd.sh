#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：在容器 cpu_moe 内后台启动 V4.1 CPU MoE 服务（NPU=4），轮询直到 ready 或超时；
#       ready 后保留运行，日志留在 /home/qch/moe-offload/run_v41_<ts>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

NPU="${NPU:-4}"
PORT="${PORT:-8144}"
WAIT_SECS="${WAIT_SECS:-600}"
RUNLOG="/home/qch/moe-offload/run_v41_${TS}.log"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 启动 V4.1 CPU MoE 服务（NPU=$NPU PORT=$PORT 等待 ${WAIT_SECS}s）"
  echo

  echo "== 1. NPU 占用 =="
  timeout 5 npu-smi info 2>&1 | head -40

  echo
  echo "== 2. 后台启动（docker exec -d，容器 cpu_moe 内） =="
  docker exec -d -e NPU="$NPU" -e PORT="$PORT" cpu_moe \
    bash -lc "cd /home/qch/moe-offload && nohup bash /home/qch/moe-offload/run_cpu_moe_v41.sh > $RUNLOG 2>&1 < /dev/null"
  echo "launched; runlog=$RUNLOG"

  echo
  echo "== 3. 轮询（最多 ${WAIT_SECS}s，每 20s） =="
  deadline=$(( $(date +%s) + WAIT_SECS ))
  ready=0
  while [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 20
    state=$(docker exec cpu_moe bash -lc "
      if curl --noproxy '*' -fsS http://127.0.0.1:$PORT/health >/dev/null 2>&1; then echo READY;
      elif pgrep -f 'run_cpu_moe_v41.sh|vllm serve' >/dev/null 2>&1; then echo RUNNING;
      else echo DEAD; fi" 2>/dev/null | tr -d '\r\n')
    last=$(docker exec cpu_moe bash -lc "tail -n 1 $RUNLOG 2>/dev/null | cut -c1-160" 2>/dev/null)
    echo "[$(date +%H:%M:%S)] state=$state | $last"
    if [ "$state" = "READY" ]; then ready=1; break; fi
    if [ "$state" = "DEAD" ]; then break; fi
  done
  echo "ready=$ready"

  echo
  echo "== 4. 服务日志（$RUNLOG，尾部 200 行） =="
  docker exec cpu_moe bash -lc "tail -200 $RUNLOG" 2>&1

  echo
  echo "== 5. 进程状态 =="
  docker exec cpu_moe bash -lc "pgrep -af 'vllm|run_cpu_moe_v41' | head -15" 2>&1

  echo
  echo "### 完成：V4.1 启动尝试（ready=$ready）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
