#!/usr/bin/env bash
# 203 base 9case → opt 9case 串行链（容器内）。
# 1) opt 单 case 冒烟（验 opt 组件）；失败则停。
# 2) base 9case（vllmBench_lite_final_base.sh，base venv）
# 3) opt 9case（vllmBench_lite_opt.sh，PGO venv + 全部优化）
set -uo pipefail
P=/home/qch/scripts/litehost_perf
STAMP=$(date +%Y%m%d_%H%M%S)
LOG=$P/chain_203_${STAMP}.log
echo "=== chain start $(date '+%F %T') stamp=$STAMP ===" > $LOG

run() {
  local name=$1 script=$2 tid=$3
  echo "[$(date '+%F %T')] START $name TEST_ID=$tid" | tee -a $LOG
  TEST_ID=$tid bash "$P/$script" >> $LOG 2>&1
  local rc=$?
  echo "[$(date '+%F %T')] END $name rc=$rc" | tee -a $LOG
  return $rc
}

cd /home/qch/scripts/litehost_perf
unset PYTHONPATH PYTHONHOME
source /opt/corex311/bin/activate

# 0. opt 单 case 冒烟（先清旧 smoke 目录）
rm -rf $P/vllmBench-final/opt-smoke_*
echo '128 128' > $P/cases_smoke_opt.txt
CASES_FILE=$P/cases_smoke_opt.txt CASE_INTERVAL=10 \
  run opt-smoke vllmBench_lite_opt.sh "opt-smoke_${STAMP}" || { echo "smoke failed; stop" | tee -a $LOG; exit 1; }

# 1. base 9case
run base vllmBench_lite_final_base.sh "1225-base_${STAMP}" || { echo "base failed; stop" | tee -a $LOG; exit 1; }

# 2. opt 9case
run opt vllmBench_lite_opt.sh "1225-opt_${STAMP}" || { echo "opt failed; stop" | tee -a $LOG; exit 1; }

echo "=== chain done $(date '+%F %T') ===" | tee -a $LOG
