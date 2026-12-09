#!/usr/bin/env bash
# Agent: 每次覆盖以下标记区间。
# 本次：**只读**。上一轮发现容器没开 host pid 模式，rank0 pid=945 是容器内的号，
#   宿主上 perf 采不到真实数据。这里查清：
#   1) 宿主上哪些进程是 vLLM 的 worker（按命令行匹配，取得宿主的真实 pid/tid）；
#   2) 容器内 pid 到宿主 pid 的映射（docker top 对照）；
#   3) 用宿主的真实 pid 采一次，取对数（本次修正取值行）；
#   4) 确认 rank 与宿主 pid 的对应关系（看哪个进程绑在哪些卡上）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-165-vllm023}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 宿主真实 pid 定位（只读）"

  echo
  echo "== 1. 容器 pid 模式 =="
  docker inspect "$CT" --format 'PidMode=[{{.HostConfig.PidMode}}] IpcMode={{.HostConfig.IpcMode}} NetworkMode={{.HostConfig.NetworkMode}}'

  echo
  echo "== 2. 宿主上 vLLM 相关进程（真实 pid）=="
  ps -eo pid,ppid,nlwp,psr,args --sort=pid 2>/dev/null \
    | grep -E "vllm.entrypoints.openai.api_server|multiprocessing|EngineCore" \
    | grep -v grep | cut -c1-180 | head -20

  echo
  echo "== 3. 容器内 pid 与宿主 pid 对照（docker top）=="
  docker top "$CT" -eo pid,ppid,args 2>/dev/null | head -15 | cut -c1-150

  echo
  echo "== 4. 用宿主的 worker pid 采一次（取对数）=="
  # 宿主上 rank 0 的 worker：ppid 是 EngineCore，命令行含 resource_tracker 或 multiprocessing spawn
  HOSTPIDS=$(ps -eo pid,args 2>/dev/null | grep -E "multiprocessing.spawn|from multiprocessing" | grep -v grep | awk '{print $1}' | head -8)
  echo "候选宿主 pid: $HOSTPIDS"
  for p in $HOSTPIDS; do
    et=$(ps -o etime= -p "$p" 2>/dev/null | tr -d ' ')
    nlwp=$(ps -o nlwp= -p "$p" 2>/dev/null | tr -d ' ')
    args=$(ps -o args= -p "$p" 2>/dev/null | cut -c1-90)
    echo "  pid=$p threads=$nlwp 已运行=$et  $args"
  done

  echo
  echo "-- 对每个候选 pid 各采 1 秒周期数（对数）--"
  for p in $HOSTPIDS; do
    v=$(perf stat -p "$p" -e cycles -- sleep 1 2>&1 | grep -E "cycles" | head -1 | sed 's/  */ /g')
    printf '  pid=%-8s %s\n' "$p" "${v:-[采不到]}"
  done

  echo
  echo "== 5. 容器内看 rank 与 pid（容器内视角，配合 docker top 换算）=="
  docker exec "$CT" bash -lc 'ps -eo pid,ppid,args | grep -E "[v]llm|[m]ultiprocessing|[E]ngineCore" | head -10' 2>/dev/null | cut -c1-150

  echo
  echo "### 完成：只读。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
