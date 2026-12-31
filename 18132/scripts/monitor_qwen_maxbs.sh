#!/usr/bin/env bash
# 18132: 只读监控 Qwen maxbs 运行（EngineCore 在跑）直到结束，30s 一行，结束即退。
#   监控对象：/home/qch/qwen_maxbs/run.log、logs/*/server.log、results/*.json、进程、GPU 占用。
set -uo pipefail

OUTDIR="${OUTDIR:-/home/qch/qwen_maxbs}"
RUNLOG=$OUTDIR/run.log
DONE=$OUTDIR/done
MAX_WAIT="${MAX_WAIT:-3600}"

start=$(date +%s)
while :; do
  now=$(date +%s); el=$((now - start))
  # 进程：qwen_maxbs 脚本 + vllm server/bench
  p_script=$(pgrep -f 'qwen_maxbs_128\.sh' | head -1)
  p_ec=$(pgrep -f 'vllm.entrypoints.openai.api_server' | head -1)
  p_bench=$(pgrep -f 'vllm.entrypoints.cli.main bench' | head -1)
  gpu=$(nvidia-smi --query-gpu=memory.used,utilization.gpu --format=csv,noheader 2>/dev/null | head -1)
  phase=$(grep -aE '^#{10} phase|^iter[0-9]+:|^converged|^probe KV|^### ' "$RUNLOG" 2>/dev/null | tail -1 | cut -c1-90)
  last_phase=$(ls -t "$OUTDIR/logs" 2>/dev/null | head -1)
  kv=$(grep -a -m1 -oE 'GPU KV cache size: [0-9,]+' "$OUTDIR/logs/$last_phase/server.log" 2>/dev/null | tail -1)
  echo "[$(date -u +%H:%M:%SZ) +${el}s] script=${p_script:-no} server=${p_ec:-no} bench=${p_bench:-no} gpu=(${gpu:-n/a}) lastlog=${last_phase:-none} ${kv:-} | ${phase:-（无阶段）}"
  [[ -f "$DONE" ]] && { echo "DONE: $(cat "$DONE")"; break; }
  if [[ -z "$p_script" && -z "$p_ec" && -z "$p_bench" ]]; then
    echo "!! 进程都不在了且无 done 文件（可能被杀/失败）"
    break
  fi
  [[ $el -ge $MAX_WAIT ]] && { echo "!! MAX_WAIT=${MAX_WAIT}s，停止监控"; break; }
  sleep 30
done

echo
echo "===== run.log 尾部 40 行 ====="
tail -40 "$RUNLOG" 2>/dev/null || echo "(无)"
echo
echo "===== 各 phase 结果摘要 ====="
for d in "$OUTDIR"/logs/*/; do
  t=$(basename "$d")
  [[ -f "$d/bench.log" ]] || continue
  echo "-- $t: $(grep -m1 -oE 'GPU KV cache size: [0-9,]+' "$d/server.log" 2>/dev/null)"
  grep -E 'Successful requests|Failed requests|Output token throughput|Total token throughput|Median TTFT|Median TPOT' "$d/bench.log" | head -6
  grep -oE 'Running: [0-9]+ reqs, Waiting: [0-9]+ reqs, GPU KV cache usage: [0-9.]+%' "$d/server.log" \
    | awk '{r=$2; w=$5; k=$11; sub("%","",k); if (r>mr) mr=r; if (w>mw) mw=w; if (k>mk) mk=k} END {printf "   max_running=%d max_waiting=%d max_kv=%s%%\n", mr, mw, mk}'
done
echo
echo "===== results json ====="
ls -la "$OUTDIR/results" 2>/dev/null | tail -8
