#!/usr/bin/env bash
# 在 235 容器内执行：停掉旧 TP2 串行链残留（只匹配 qwen3-8b-w8a8），清理半成品目录，
# 然后后台启动 base/opt 并行链。
# 注意：本脚本文件名不含 vllmBench_lite_*_tp2.sh / api_server 关键字，避免 pgrep 自杀。
set -uo pipefail
P=/home/qch/scripts/litehost_perf
CT=corex5-v0.23.0

echo "### server: 235 (in-container: stop old TP2 + start parallel)"
echo "===== 1. 停旧进程（按命令行精确匹配） ====="
for pat in 'chain_235_tp2.sh' 'vllmBench_lite_base_tp2.sh' 'vllmBench_lite_opt_tp2.sh' 'chain_235_tp2_parallel.sh'; do
  echo "-- $pat --"
  pgrep -af "$pat" | grep -v stop_and_start_parallel | head -3 || true
  pids=$(pgrep -f "$pat" | tr '\n' ' ')
  for pid in $pids; do
    if [ "$pid" != "$$" ] && [ "$pid" != "$PPID" ]; then
      # 避免杀掉本脚本自身（strip：判断命令是否包含 stop_and_start_parallel）
      if ! tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null | grep -q 'stop_and_start_parallel'; then
        kill "$pid" 2>/dev/null || true
      fi
    fi
  done
done
echo "-- 清理 api_server（带 qwen3-8b-w8a8） --"
for pid in $(pgrep -x python3 2>/dev/null || true); do
  cl=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null || true)
  case "$cl" in
    *api_server*qwen3-8b-w8a8*) echo "kill $pid"; kill "$pid" 2>/dev/null || true;;
  esac
done
sleep 4
echo "-- 残留进程 --"
for pat in 'chain_235_tp2' 'vllmBench_lite_.*_tp2' 'api_server' 'chain_235_tp2_parallel'; do
  pgrep -af "$pat" | grep -v stop_and_start_parallel | head -3 || true
done
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'

echo
echo "===== 2. 清理半成品目录 ====="
ls -dt "$P"/vllmBench-tp2/* 2>/dev/null | head -8 || true
rm -rf "$P"/vllmBench-tp2/tp2-opt-smoke_* "$P"/vllmBench-tp2/tp2-base_2* "$P"/vllmBench-tp2/tp2-opt_2* 2>/dev/null || true
echo "-- 剩余 --"; ls -dt "$P"/vllmBench-tp2/* 2>/dev/null | head -5 || true

echo
echo "===== 3. 启动并行链 ====="
cd "$P"
nohup bash "$P/chain_235_tp2_parallel.sh" > "$P/chain_235_tp2_par_nohup.log" 2>&1 &
echo "started pid=$!"
sleep 12
echo "-- log --"
log=$(ls -t "$P"/chain_235_tp2_par_*.log 2>/dev/null | head -1)
echo "log=$log"
[ -n "$log" ] && tail -8 "$log"
echo "-- 进程 --"
pgrep -af 'chain_235_tp2_parallel|head' | head -3 || true
for pid in $(pgrep -x python3 2>/dev/null || true); do
  cl=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null || true)
  case "$cl" in *api_server*) echo "$pid ${cl:0:180}";; esac
done
echo "-- 端口 --"
ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '尚未监听'
echo "### done"
