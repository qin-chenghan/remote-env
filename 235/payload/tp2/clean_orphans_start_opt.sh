#!/usr/bin/env bash
# 235 容器内：清掉占着 GPU2/3 的孤儿 vLLM worker（不动正在跑的 base 进程树），然后单独重起 opt。
set -uo pipefail
P=/home/qch/scripts/litehost_perf

echo "### server: 235 (clean orphan GPU procs on 2,3 + restart opt only)"

echo "===== 1. 当前 GPU 进程与进程树 ====="
docker_ixsmi() { ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null || true; }
ixsmi_all=$(ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null || true)
echo "$ixsmi_all" | tail -20

echo "-- 所有含 vllm/multiprocessing/chain 的进程（pid ppid etime cmd）--"
ps -eo pid,ppid,etime,cmd | grep -E 'api_server|multiprocessing|vllmBench_lite_.*_tp2|chain_235_tp2' | grep -v grep | head -20

echo "-- 当前 base 进程树（要保留）--"
chain_pid=$(pgrep -f 'chain_235_tp2_parallel.sh' | head -1 || true)
echo "chain_pid=$chain_pid"
base_api=$(pgrep -af 'api_server' | awk '/port 8848/ {print $1}' || true)
echo "base_api(8848)=$base_api"
base_script=$(pgrep -f 'vllmBench_lite_base_tp2.sh' | head -1 || true)
echo "base_script=$base_script"

echo
echo "===== 2. 识别并停止孤儿（不属于 base 进程树的 vllm worker）====="
# 保留集合：chain_pid, base_script, base_api 及其全部子孙
keep=""
add_tree() {
  local root="$1"; [ -z "$root" ] && return
  keep="$keep $root"
  local kids
  kids=$(ps -eo pid,ppid | awk -v p="$root" '$2==p {print $1}')
  for k in $kids; do add_tree "$k"; done
}
add_tree "$chain_pid"; add_tree "$base_script"; add_tree "$base_api"
echo "keep pids:$keep"

# 孤儿 = 命令行匹配 qwen3-8b-w8a8 或 python3.11 的 vllm/worker/multiproc 进程，且不在 keep 里
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  [ "$pid" = "$$" ] && continue
  [ "$pid" = "$PPID" ] && continue
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  [ -z "$cl" ] && continue
  case "$cl" in
    *qwen3-8b-w8a8*|*multiprocessing*spawn_main*|*vllm.v1.worker*|*EngineCore*|*GPUWorker*)
      case " $keep " in
        *" $pid "*) echo "KEEP $pid ${cl:0:110}";;
        *) echo "KILL $pid ${cl:0:110}"; kill -9 "$pid" 2>/dev/null || true;;
      esac
      ;;
  esac
done
sleep 3
echo "-- 清理后残留（应只剩 base）--"
ps -eo pid,ppid,etime,cmd | grep -E 'api_server|multiprocessing' | grep -v grep | head -10

echo "-- GPU 使用 --"
( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6

echo
echo "===== 3. 单独重起 opt（GPU 2,3 / CPU 192-287 / 8849）====="
ss -lnt 2>/dev/null | grep -E ':8849[[:space:]]' && echo 'WARN: 8849 still listening' || echo '8849 free'
cd "$P"
STAMP=$(date +%Y%m%d_%H%M%S)
TID="tp2-opt_${STAMP}"
echo "TEST_ID=$TID"
nohup env TEST_ID="$TID" GPU_LIST=2,3 CPU_RANGE=192-287 PORT=8849 \
  bash "$P/vllmBench_lite_opt_tp2.sh" > "$P/tp2_opt_run_${STAMP}.log" 2>&1 &
echo "started pid=$!"
sleep 15
echo "-- opt 日志头 --"
head -12 "$P/tp2_opt_run_${STAMP}.log" 2>/dev/null
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '尚未监听'
echo "-- api_server 进程 --"
for f in /proc/[0-9]*/cmdline; do pid=${f#/proc/}; pid=${pid%/cmdline}; cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true); case "$cl" in *api_server*qwen3-8b-w8a8*) echo "$pid ${cl:0:130}";; esac; done
echo "### done"
