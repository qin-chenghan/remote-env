#!/usr/bin/env bash
# 192（容器内）：TP2 timeline 串行链：torch_base → torch_opt → ixsys_base → ixsys_opt；任一失败即停
set -uo pipefail
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_timeline_chain.log
: > "$LOG"
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
wait_port_free() {
  local i
  for i in $(seq 1 90); do
    if ! ss -ltn 2>/dev/null | grep -q ':8848 '; then return 0; fi
    sleep 10
  done
  log "ERROR: 端口 8848 被占用超过 15 分钟"
  return 1
}
run_one() {
  local f="$1"
  log "开始 $f"
  wait_port_free || { log "ABORT: 端口占用"; return 1; }
  bash "$D/$f"
  local rc=$?
  log "结束 $f rc=$rc"
  if (( rc != 0 )); then
    log "ABORT: $f 失败(rc=$rc)，链路终止"
    return 1
  fi
  sleep 60
  return 0
}
log "=== TP2 timeline 链路启动 ==="
run_one vllmBench_lite_final_torch_base_tp2.sh || exit 1
run_one vllmBench_lite_final_torch_opt_tp2.sh  || exit 1
run_one vllmBench_lite_final_ixsys_base_tp2.sh || exit 1
run_one vllmBench_lite_final_ixsys_opt_tp2.sh  || exit 1
log "=== 全部结束 ==="
