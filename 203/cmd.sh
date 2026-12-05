#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-corex5-py311}"
BASE="${BASE:-/home/qch/opt203}"
PREFIX="${PREFIX:-/opt/corex311}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮写入：部署插件到 /home/qch/opt203、预编译 JIT、跑两臂 9 case。"
  echo "### 不装包、不改共享 venv、不删他人文件；已有 runs/work 会拒绝覆盖。"

  echo
  echo "== 0. 宿主预检 =="
  id
  df -h / /home | tail -2
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  echo "itr_multi_compute_engine: $(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"
  if ss -ltn 2>/dev/null | grep -qE ':8848[[:space:]]'; then echo "8848 已监听，中止"; exit 1; fi
  if pgrep -af '[v]llm.entrypoints' >/dev/null 2>&1; then echo "已有 vLLM 进程，中止"; exit 1; fi
  if pgrep -af '[/]usr/local/corex/bin/ixsys' >/dev/null 2>&1; then echo "已有 ixsys 进程，中止"; exit 1; fi
  USED=$(/usr/local/corex/bin/ixsmi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null | tr -d ' ' | sort -n | tail -1)
  echo "GPU 最大已用显存: ${USED:-?} MiB"
  if [[ "$USED" =~ ^[0-9]+$ ]] && (( USED > 1024 )); then
    echo "GPU 显存占用偏高，中止（共享机器预检）"; exit 1
  fi

  echo
  echo "== 1. 容器 =="
  if [[ "$(docker inspect "$CT" --format '{{.State.Running}}' 2>/dev/null)" != "true" ]]; then
    echo "写入：docker start $CT"
    docker start "$CT" >/dev/null 2>&1
  fi
  READY=0
  for i in $(seq 1 30); do
    if docker exec "$CT" true 2>/dev/null; then READY=1; break; fi
    sleep 1
  done
  [[ "$READY" == 1 ]] || { echo "容器不可用，中止"; exit 1; }
  echo "容器可用"

  echo
  echo "== 2. 部署插件与驱动（写入 $BASE） =="
  SRCPLUG="$DIR/plugin"
  [[ -f "$SRCPLUG/vllm_prefill_fuse/__init__.py" ]] || { echo "repo 缺 prefill 插件"; exit 1; }
  [[ -f "$SRCPLUG/vllm_qkkv_fuse/__init__.py" ]] || { echo "repo 缺 qkkv 插件"; exit 1; }
  if [[ -e "$BASE/plugin" ]]; then
    mv "$BASE/plugin" "$BASE/plugin.bak-$TS"
    echo "旧 plugin 已移到 $BASE/plugin.bak-$TS"
  fi
  mkdir -p "$BASE/plugin" "$BASE/build"
  cp -a "$SRCPLUG/." "$BASE/plugin/"
  cp -a "$DIR/scripts/run_1205_203.sh" "$BASE/run_1205_203.sh"
  chmod +x "$BASE/run_1205_203.sh"
  echo "--- 已部署 ---"
  find "$BASE/plugin" -maxdepth 2 -type f | sort
  md5sum "$BASE/plugin/vllm_prefill_fuse/__init__.py" "$BASE/plugin/vllm_qkkv_fuse/__init__.py" "$BASE/plugin/vllm_qkkv_fuse/kernel.py"
  echo "--- 现有结果/工作目录 ---"
  ls -ld "$BASE"/runs "$BASE"/work 2>/dev/null || echo "（尚无 runs/work）"

  echo
  echo "== 3. 顺序采集：base 9 case → 插件 9 case =="
  docker exec "$CT" bash -lc 'cd /home/qch/opt203 && bash run_1205_203.sh'
  RC=$?
  echo "driver rc=$RC"

  echo
  echo "== 4. 结果 =="
  for a in base opt; do
    echo "---- $a ----"
    if [[ -f "$BASE/runs/$a/summary.csv" ]]; then
      head -1 "$BASE/runs/$a/summary.csv"
      tail -n +2 "$BASE/runs/$a/summary.csv"
    else
      echo "（缺 $BASE/runs/$a/summary.csv）"
    fi
  done
  ls -l "$BASE"/DRIVER_DONE_1205 "$BASE"/DRIVER_FAILED_1205 2>/dev/null || true
  echo "driver.log: $BASE/driver.log"
  # ---- 命令结束 ----

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
