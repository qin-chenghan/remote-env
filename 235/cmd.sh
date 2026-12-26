#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（部署脚本 + 后台启动，不改环境）。
#   部署 235 版 TP2 torch-profiler 采集脚本（base/opt，3 case：1/2048、2048/1、1024/1024），
#   后台串行运行，产物在 /home/qch/scripts/litehost_perf/vllmBench-tp2-final/。
#   预计 2 小时左右（base ~70min + opt ~55min + 间隔）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TP2="$DIR/payload/tp2"
CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署 235 TP2 torch-profiler 脚本 + 后台启动串行链"
  echo

  echo "===== 1. 预检（端口 / GPU / 目录 / procutil） ====="
  docker exec "$CT" bash -lc "
    ss -lnt 2>/dev/null | grep -E ':(8848)[[:space:]]' || echo '8848 free'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
    ls -l $P/procutil.py 2>&1
    df -h /home | tail -1
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:100}\";; esac; done
  " 2>&1
  echo

  echo "===== 2. 部署脚本 ====="
  cp -f "$TP2/vllmBench_lite_torch_base_tp2.sh" "$P/vllmBench_lite_torch_base_tp2.sh"
  cp -f "$TP2/vllmBench_lite_torch_opt_tp2.sh"  "$P/vllmBench_lite_torch_opt_tp2.sh"
  cp -f "$TP2/chain_235_tp2_torch.sh"          "$P/chain_235_tp2_torch.sh"
  chmod +x "$P/vllmBench_lite_torch_base_tp2.sh" "$P/vllmBench_lite_torch_opt_tp2.sh" "$P/chain_235_tp2_torch.sh"
  bash -n "$P/vllmBench_lite_torch_base_tp2.sh" && bash -n "$P/vllmBench_lite_torch_opt_tp2.sh" && bash -n "$P/chain_235_tp2_torch.sh" && echo "syntax OK"
  grep -nE 'MODEL_PATH=|GPU_LIST=|CPU_RANGE=|ROOT=|PLUGIN_PATH=|HUGE_ROOT=|MIMALLOC_LIB=' "$P/vllmBench_lite_torch_base_tp2.sh" "$P/vllmBench_lite_torch_opt_tp2.sh" | head -20
  echo

  echo "===== 3. 后台启动链（容器内，nohup） ====="
  docker exec "$CT" bash -lc "
    cd $P
    rm -rf $P/vllmBench-tp2-final 2>/dev/null || true
    nohup bash $P/chain_235_tp2_torch.sh > $P/chain_235_tp2_torch_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 20
  echo "-- 链日志 --"
  docker exec "$CT" bash -lc "ls -t $P/chain_235_tp2_torch_*.log 2>/dev/null | head -1 | xargs -r cat" 2>&1 | tail -20
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_tp2_torch|vllmBench_lite_torch' | head -5 || true
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:120}\";; esac; done
  " 2>&1
  echo
  echo "### 完成：235 TP2 torch 链已后台启动（约 2 小时）"
} 2>&1 | tee "$OUT"
