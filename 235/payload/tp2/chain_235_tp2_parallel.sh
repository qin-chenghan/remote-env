#!/usr/bin/env bash
# 235 TP2 并行链（容器内）：base 与 opt 同时跑，各占一组 NUMA + 2 卡。
#   base: GPU 0,1（NUMA0 / 2b,2e）+ CPU 0-95   + 端口 8848
#   opt : GPU 2,3（NUMA2 / a5,a8）+ CPU 192-287 + 端口 8849
set -uo pipefail
P=/home/qch/scripts/litehost_perf
STAMP=$(date +%Y%m%d_%H%M%S)
LOG=$P/chain_235_tp2_par_${STAMP}.log
echo "=== parallel chain start $(date '+%F %T') stamp=$STAMP ===" > $LOG

cd "$P"
unset PYTHONPATH PYTHONHOME

run() {
  local name=$1
  shift
  echo "[$(date '+%F %T')] START $name" | tee -a $LOG
  "$@" >> $LOG 2>&1
  local rc=$?
  echo "[$(date '+%F %T')] END $name rc=$rc" | tee -a $LOG
  return $rc
}

# 1. base（GPU 0,1 / NUMA0 / 8848）与 opt（GPU 2,3 / NUMA2 / 8849）并行
run base env TEST_ID="tp2-base_${STAMP}" GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \
  bash "$P/vllmBench_lite_base_tp2.sh" &
PB=$!

run opt env TEST_ID="tp2-opt_${STAMP}" GPU_LIST=2,3 CPU_RANGE=192-287 PORT=8849 \
  bash "$P/vllmBench_lite_opt_tp2.sh" &
PO=$!

rcb=0; rco=0
wait $PB || rcb=$?
wait $PO || rco=$?
echo "[$(date '+%F %T')] base rc=$rcb | opt rc=$rco" | tee -a $LOG
echo "=== parallel chain done $(date '+%F %T') rcb=$rcb rco=$rco ===" | tee -a $LOG
(( rcb == 0 && rco == 0 ))
