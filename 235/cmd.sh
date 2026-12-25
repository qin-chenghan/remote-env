#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。全部停干净后重新启动 TP2 base/opt 并行链。
#   启动前先确认：无残留 vllm 进程、GPU 显存空、8848/8849 可绑（SO_REUSEADDR）
#   再等 60s 让端口彻底释放，然后启动。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
TP2="$DIR/payload/tp2"
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：启动 235 TP2 base/opt 并行链"
  echo

  echo "===== 1. 预检（无残留 + GPU 空 + 端口可绑） ====="
  docker exec "$CT" bash -lc "
    echo '-- 残留 vllm 进程 --'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*|*vllmBench_lite_.*_tp2*|*chain_235_tp2*) echo \"\$pid \${cl:0:100}\";; esac; done
    echo '-- 端口 --'
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
    echo '-- 显存 --'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
    echo '-- 模型 --'
    ls -l /home/models/qwen3-8b-w8a8/model.safetensors
  " 2>&1

  echo
  echo "===== 2. 等待 60s 让端口彻底释放 ====="
  sleep 60
  docker exec "$CT" bash -lc "ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free after wait'" 2>&1

  echo
  echo "===== 3. 确认脚本就位 ====="
  ls -la "$P/chain_235_tp2_parallel.sh" "$P/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh" 2>&1 | head -5
  grep -c 'SO_REUSEADDR' "$P/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh" 2>/dev/null

  echo
  echo "===== 4. 后台启动并行链 ====="
  docker exec "$CT" bash -lc "
    cd $P
    rm -rf $P/vllmBench-tp2/tp2-* 2>/dev/null || true
    nohup bash $P/chain_235_tp2_parallel.sh > $P/chain_235_tp2_par_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 20
  echo "-- 链日志 --"
  docker exec "$CT" bash -lc "ls -t $P/chain_235_tp2_par_*.log 2>/dev/null | head -1 | xargs -r tail -12" 2>&1
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:130}\";; esac; done
    pgrep -af 'chain_235_tp2_parallel|vllmBench_lite_.*_tp2.sh' | head -5 || true
  " 2>&1
  echo "-- 端口 --"
  docker exec "$CT" bash -lc "ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '尚未监听（可能还在加载模型）'" 2>&1
  echo
  echo "### 完成：并行链已启动"
} 2>&1 | tee "$OUT"
