#!/usr/bin/env bash
# 192 采集监控：每 60s 追加一行状态到 monitor_1219.log
# 用法（宿主）: setsid nohup bash monitor_1219_base.sh >/dev/null 2>&1 &
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
LOG=$D/monitor_1219.log
RUNLOG=$D/final_base_run.log
: "${MON_INTERVAL:=60}"
: "${MON_ONCE:=0}"

snap() {
  local ts cur step base
  ts=$(date '+%F %T')
  step=$(grep -E '^\[.*\] ---- \[|全部结束|done\] rc=' "$RUNLOG" 2>/dev/null | tail -1 | tr -d '\n')
  base=$(grep -oE 'OUT=[^ ]*' "$RUNLOG" 2>/dev/null | tail -1 | cut -d= -f2)
  [ -n "$base" ] || base=$(ls -dt "$D"/vllmBench-final/1219-final-* 2>/dev/null | head -1)
  local dirs="-" size="-"
  if [ -n "$base" ]; then
    dirs=$(ls -d "$base"/bs8_* 2>/dev/null | wc -l | tr -d ' ')
    size=$(du -sh "$base" 2>/dev/null | cut -f1)
  fi
  local proc alive
  proc=$(pgrep -af 'run_1219_base|vllmBench_lite_final' | grep -v pgrep | head -2 | tr '\n' ';')
  alive=${proc:+yes}; alive=${alive:-no}
  local gpu mem
  gpu=$(LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null | tr '\n' ',' | sed 's/,$//')
  mem=$(free -g | awk '/Mem:/{print $3"/"$2"G"}')
  local dfh load
  dfh=$(df --output=avail -BG /home 2>/dev/null | tail -1 | tr -dc '0-9')
  load=$(awk '{print $1}' /proc/loadavg)
  local cur_trace
  cur_trace=$(grep -oE '[0-9]+/[0-9]+' <(echo "$step") | tail -1)
  printf '%s | alive=%s | %s | case=%s | cases_done=%s | size=%s | /home_free=%sG | load=%s | mem=%s | gpu=%s | %s\n' \
    "$ts" "$alive" "${cur_trace:-?}" "$(basename "${base:-none}")" "$dirs" "$size" "${dfh:-?}" "$load" "$mem" "${gpu:-?}" "$step" >> "$LOG"
}

if [ "$MON_ONCE" = 1 ]; then snap; exit 0; fi
trap 'exit 0' TERM INT
while true; do
  snap
  sleep "$MON_INTERVAL"
done
