#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。部署 192 TP2 timeline 四份脚本 + 串行链，dry-run 后后台启动（仅 192）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_timeline_chain.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署并启动 192 TP2 timeline（torch/ixsys × base/opt，3 case）"

  echo
  echo "===== 1. 前置检查 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  for c in 64 96 127; do echo "cpu$c max=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null) cur=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq 2>/dev/null)"; done
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench|api_server|ixsys' | grep -v pgrep | head -4" || echo "无进程"
  df -h /home | tail -1
  ls -la "$D/vllmBench-tp2-final" 2>/dev/null || echo "(vllmBench-tp2-final 不存在，首次创建)"

  echo
  echo "===== 2. 部署四份脚本 + chain ====="
  for f in vllmBench_lite_final_torch_base_tp2.sh vllmBench_lite_final_torch_opt_tp2.sh vllmBench_lite_final_ixsys_base_tp2.sh vllmBench_lite_final_ixsys_opt_tp2.sh chain_tp2_timeline.sh; do
    cp -f "$DIR/tp2/$f" "$D/$f"
    chmod +x "$D/$f"
    bash -n "$D/$f" && echo "ok $f"
  done

  echo
  echo "===== 3. 容器内 dry-run ====="
  docker exec corex5-py311 bash -lc "D=$D; for f in vllmBench_lite_final_torch_base_tp2.sh vllmBench_lite_final_torch_opt_tp2.sh vllmBench_lite_final_ixsys_base_tp2.sh vllmBench_lite_final_ixsys_opt_tp2.sh; do echo \"--- \$f\"; HOST_DRY_RUN=1 bash \$D/\$f 2>&1 | grep -E 'OUT=|SERVER:|CASES|ERROR' | cut -c1-200; done" 2>&1

  echo
  echo "===== 4. 后台启动串行链 ====="
  running=$(docker exec corex5-py311 bash -lc "pgrep -af '^bash ./chain_tp2_timeline.sh|^bash /home/qch/scripts/litehost_perf/vllmBench_lite_final_.*_tp2.sh' | grep -v pgrep | head -3")
  echo "running=[$running]"
  if [[ -n "$running" ]]; then
    echo "已有 TP2 任务在跑，跳过启动"
  else
    : > "$LOG"
    docker exec -d corex5-py311 bash -lc "cd $D && bash ./chain_tp2_timeline.sh > $LOG 2>&1"
    sleep 15
    echo "-- 进程 --"
    docker exec corex5-py311 bash -lc "pgrep -af 'chain_tp2_timeline|vllmBench_lite_final_.*_tp2|api_server|ixsys' | grep -v pgrep | head -5"
    echo "-- 日志头 --"
    tail -8 "$LOG" 2>/dev/null
    echo "进度: docker exec corex5-py311 bash -lc 'tail -f $LOG'"
    echo "结果: $D/vllmBench-tp2-final/"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
