#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。采 235 TP2 base torch 单 case 128/128（补齐
#   与 32 的 tp2-torch-base128_20261228_100545 对齐的 950 侧数据）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：235 TP2 base torch 单 case 128/128"
  echo

  echo "===== 1. 预检 ====="
  docker exec "$CT" bash -lc "
    ss -lnt 2>/dev/null | grep -E ':(8848)[[:space:]]' || echo '8848 free'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -4
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
    ls -l $P/vllmBench_lite_torch_base_tp2.sh $P/procutil.py 2>&1
    ls -l /home/z00992651/opt/corex311/bin/python3 2>&1
    df -h /home | tail -1
  " 2>&1
  echo

  echo "===== 2. 后台启动单 case 128/128 ====="
  docker exec "$CT" bash -lc "
    cd $P
    printf '128 128\\n' > $P/case_only_128_128.txt
    STAMP=\$(date +%Y%m%d_%H%M%S)
    LOG=$P/torch_base128_235_\$STAMP.log
    echo log=\$LOG
    nohup env PREFIX=/home/z00992651/opt/corex311 GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \\
      CASES_FILE=$P/case_only_128_128.txt TEST_ID=tp2-torch-base128_\$STAMP \\
      bash $P/vllmBench_lite_torch_base_tp2.sh > \$LOG 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 50
  echo "-- 日志 --"
  docker exec "$CT" bash -lc "ls -t $P/torch_base128_235_*.log 2>/dev/null | head -1 | xargs -r tail -12" 2>&1
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "
    pgrep -af 'vllmBench_lite_torch_base_tp2' | grep -v pgrep | head -3 || echo '无脚本进程'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
  " 2>&1
  echo
  echo "### 完成：235 TP2 base torch 128/128 已启动（约 4 分钟）"
} 2>&1 | tee "$OUT"
