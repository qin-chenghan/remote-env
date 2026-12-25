#!/usr/bin/env bash
# 235 容器内：彻底停掉本次 TP2 实验的全部 vLLM/TP2 进程（含孤儿 worker）。
# 判定规则（只认本次实验，避免误伤他人）：
#  1) 命令行匹配：chain_235_tp2*.sh / vllmBench_lite_*_tp2.sh / stop_and_start* / force_stop* / clean_orphans*
#  2) api_server 且带 --port 8848|8849 且模型为 /home/models/qwen3-8b-w8a8
#  3) 以上进程的后代（递归）
#  4) 兜底：持有 /dev/iluvatar* fd，且 /proc/<pid>/environ 含本次实验环境
#     （LIGHTHOST_SESSION 或 PYTHONPATH 含 /home/qch/scripts/litehost_perf 或 venv 路径 /home/qch/opt/corex311-cpython-vllm、/home/z00992651/opt/corex311）
#  排除：自身、自身祖先、1/2 号进程
# 停止顺序：先 TERM，5s 后 KILL（-9），最后核验残留进程 / 显存 / 端口。
set -uo pipefail

self=$$
ppid=$PPID
ppid_of() { awk '{print $4}' /proc/$1/stat 2>/dev/null || true; }

# 自身祖先链（排除）
anc=""
x=$self
for _ in $(seq 1 40); do
  y=$(ppid_of "$x")
  if [ -z "$y" ] || [ "$y" = "0" ] || [ "$y" = "1" ]; then break; fi
  anc="$anc $y"; x=$y
done

is_anc() { case " $anc " in *" $1 "*) return 0;; esac; return 1; }

env_is_ours() {
  local pid="$1"
  local e
  e=$(tr '\0' '\n' < /proc/$pid/environ 2>/dev/null || true)
  case "$e" in
    *LIGHTHOST_SESSION=*) return 0;;
    *"PYTHONPATH=/home/qch/scripts/litehost_perf"*) return 0;;
    *"PYTHONPATH="*"home/qch/scripts/litehost_perf"*) return 0;;
    *"/home/qch/opt/corex311-cpython-vllm"*) return 0;;
    *"/home/z00992651/opt/corex311"*) return 0;;
  esac
  return 1
}

declare -A cand
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  [ "$pid" = "$self" ] && continue
  [ "$pid" = "$ppid" ] && continue
  is_anc "$pid" && continue
  [ -d "/proc/$pid" ] || continue
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  [ -z "$cl" ] && continue
  hit=0
  case "$cl" in
    *chain_235_tp2*.sh*|*vllmBench_lite_base_tp2.sh*|*vllmBench_lite_opt_tp2.sh*|*stop_and_start_parallel.sh*|*force_stop_and_start.sh*|*clean_orphans_start_opt.sh*|*nuke_all_tp2.sh*) hit=1;;
    *api_server*--port\ 8848*|*api_server*--port\ 8849*) env_is_ours "$pid" && hit=1;;
    *api_server*qwen3-8b-w8a8*) hit=1;;
  esac
  if [ $hit = 0 ]; then
    if ls -l /proc/$pid/fd/* 2>/dev/null | grep -q '/dev/iluvatar' && env_is_ours "$pid"; then hit=1; fi
  fi
  if [ $hit = 1 ]; then cand[$pid]=1; fi
done

# 把候选的后代也纳入（迭代到不动点）
changed=1
while [ "$changed" = 1 ]; do
  changed=0
  for f in /proc/[0-9]*/stat; do
    q=${f#/proc/}; q=${q%/stat}
    [ "$q" = "$self" ] && continue
    [ "$q" = "$ppid" ] && continue
    is_anc "$q" && continue
    pp=$(ppid_of "$q")
    if [ -n "${cand[$pp]:-}" ] && [ -z "${cand[$q]:-}" ]; then cand[$q]=1; changed=1; fi
  done
done

echo "self=$self ppid=$ppid ancestors=[$anc]"
echo "-- 待停进程（${#cand[@]}）--"
for pid in "${!cand[@]}"; do
  cl=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null || true)
  printf '  %s ppid=%s %s\n' "$pid" "$(ppid_of "$pid")" "${cl:0:150}"
done

if [ ${#cand[@]} -eq 0 ]; then
  echo "没有需要停止的进程"
else
  echo "-- TERM --"
  for pid in "${!cand[@]}"; do kill "$pid" 2>/dev/null || true; done
  sleep 5
  echo "-- 复查并 KILL --"
  for pid in "${!cand[@]}"; do
    if [ -d "/proc/$pid" ]; then
      cl=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null || true)
      echo "KILL -9 $pid ${cl:0:120}"
      kill -9 "$pid" 2>/dev/null || true
    fi
  done
  sleep 3
fi

echo "-- 残留检查：命令行匹配 --"
found=0
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  [ "$pid" = "$self" ] && continue
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  case "$cl" in
    *api_server*qwen3-8b-w8a8*|*api_server*qwen3-32B*|*vllmBench_lite_.*_tp2.sh*|*chain_235_tp2*.sh*)
      echo "left $pid ${cl:0:120}"; found=1;;
  esac
done
[ $found = 0 ] && echo "无残留"

echo "-- 残留检查：持有 /dev/iluvatar 的进程 --"
found=0
for pid in $(ls -d /proc/[0-9]* 2>/dev/null | sed 's#/proc/##' | sort -n); do
  [ "$pid" = "$self" ] && continue
  is_anc "$pid" && continue
  if ls -l /proc/$pid/fd/* 2>/dev/null | grep -q '/dev/iluvatar'; then
    cl=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null || true)
    echo "  gpu-fd $pid ${cl:0:120}"; found=1
  fi
done
[ $found = 0 ] && echo "无"

echo "-- 显存 --"
( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
echo "### done"
