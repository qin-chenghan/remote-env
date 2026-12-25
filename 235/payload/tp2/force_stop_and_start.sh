#!/usr/bin/env bash
# 235 容器内：强制停掉所有 qwen3-8b-w8a8 的 vLLM/TP2 进程（-9），清目录，重启 base/opt 并行链。
set -uo pipefail
P=/home/qch/scripts/litehost_perf

echo "### server: 235 (force stop TP2 + start parallel)"
echo "===== 1. 强制停进程（/proc cmdline 匹配，不含自身） ====="
self=$$
ppid=$PPID
killed=0
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  [ "$pid" = "$self" ] && continue
  [ "$pid" = "$ppid" ] && continue
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  case "$cl" in
    *api_server*qwen3-8b-w8a8*|*vllmBench_lite_*_tp2.sh*|*chain_235_tp2*.sh*|*stop_and_start_parallel.sh*)
      if ! echo "$cl" | grep -q 'force_stop_and_start'; then
        echo "kill -9 $pid ${cl:0:120}"
        kill -9 "$pid" 2>/dev/null || true
        killed=$((killed+1))
      fi
      ;;
  esac
done
echo "killed=$killed"
sleep 3
# 再扫一遍残留
left=0
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  [ "$pid" = "$self" ] && continue
  [ "$pid" = "$ppid" ] && continue
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  case "$cl" in
    *api_server*qwen3-8b-w8a8*|*vllmBench_lite_*_tp2.sh*|*chain_235_tp2*.sh*)
      echo "still: $pid ${cl:0:120}"; kill -9 "$pid" 2>/dev/null || true; left=$((left+1));;
  esac
done
sleep 2
echo "left=$left"
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
# 等端口可绑（SO_REUSEADDR，忽略 TIME_WAIT），最多 60s
for port in 8848 8849; do
  for i in $(seq 1 60); do
    python3 - "$port" <<'PORTCHK' && break
import socket,sys
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
try:
    s.bind(('127.0.0.1',int(sys.argv[1])))
finally:
    s.close()
PORTCHK
    sleep 1
  done
  echo "port $port ready check done"
done

echo
echo "===== 2. 清半成品目录 ====="
ls -dt "$P"/vllmBench-tp2/* 2>/dev/null | head -8 || true
rm -rf "$P"/vllmBench-tp2/tp2-opt-smoke_* "$P"/vllmBench-tp2/tp2-base_2* "$P"/vllmBench-tp2/tp2-opt_2* 2>/dev/null || true
echo "-- 剩余 --"; ls -dt "$P"/vllmBench-tp2/* 2>/dev/null | head -5 || true

echo
echo "===== 3. 启动并行链 ====="
cd "$P"
nohup bash "$P/chain_235_tp2_parallel.sh" > "$P/chain_235_tp2_par_nohup.log" 2>&1 &
echo "started pid=$!"
sleep 12
log=$(ls -t "$P"/chain_235_tp2_par_*.log 2>/dev/null | head -1)
echo "log=$log"
[ -n "$log" ] && tail -10 "$log"
echo "-- 进程（api_server）--"
for f in /proc/[0-9]*/cmdline; do
  pid=${f#/proc/}; pid=${pid%/cmdline}
  cl=$(tr '\0' ' ' < "$f" 2>/dev/null || true)
  case "$cl" in *api_server*qwen3-8b-w8a8*) echo "$pid ${cl:0:150}";; esac
done
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '尚未监听'
echo "### done"
