#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。重采 235 TP2 base torch 单 case 128/128：
#   1) 只读预检：宿主机 ixsmi（GPU 0/1 显存/进程）、8848/8849、相关进程、容器状态；
#   2) 上次 103121 数据异常（步长 16.5ms、allreduce 3.26ms/call），旧目录挪到 _bad/；
#   3) 后台启动同 12-26 的 base 配置采集，启动后采样 ixsmi 两次确认无其他负载上卡。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
IX="$(command -v ixsmi 2>/dev/null || true)"
[ -z "$IX" ] && [ -x /usr/local/corex/bin/ixsmi ] && IX=/usr/local/corex/bin/ixsmi
RERUN=0

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重采 235 TP2 base torch 单 case 128/128（含 GPU 预检）"
  echo

  echo "===== 1. 只读预检：GPU / 进程 / 端口 / 容器 ====="
  echo "ixsmi=$IX"
  if [ -n "$IX" ]; then
    timeout 15 "$IX" 2>&1 | sed -n '1,60p'
    for g in 0 1; do
      used=$(timeout 10 "$IX" --query-gpu=memory.used --format=csv,noheader,nounits -i "$g" 2>/dev/null | tr -d ' \r\n')
      echo "gpu$g memory.used=${used:-?} MiB"
    done
  else
    echo "ixsmi 不可用；退化为进程/端口检查"
  fi
  echo "-- 端口 8848/8849 --"
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"
  echo "-- 相关进程 --"
  ps -eo pid,etime,pcpu,cmd | grep -E 'api_server|vllmBench_lite|chain_235|ixsys' | grep -v grep | head -10 || true
  pgrep -af 'qwen3-8b-w8a8' | grep -v pgrep | head -5 || echo "无 qwen3-8b-w8a8 进程"
  echo "-- 负载 --"
  uptime
  echo "-- 容器 --"
  docker inspect -f '{{.State.Running}}' "$CT" 2>/dev/null || echo "容器不存在"
  echo

  echo "===== 2. 上次异常运行的只读线索 ====="
  docker exec "$CT" bash -lc "
    d=$P/vllmBench-tp2-final/tp2-torch-base128_20261228_103121
    [ -d \"\$d\" ] && {
      echo \"dir exists: \$d\"
      cat \$d/config.txt 2>/dev/null | head -8
      ls -la \$d/logs 2>/dev/null | head -5
      for f in \$d/logs/server*.log; do
        [ -f \"\$f\" ] || continue
        echo \"-- \$f\"
        grep -icE 'error|exception|timeout|fail' \$f 2>/dev/null | sed 's/^/  error-ish lines: /'
        grep -iE 'error|exception|timeout|fail|warn' \$f 2>/dev/null | head -8
        tail -2 \$f
      done
    } || echo 'no old dir'
  " 2>&1 | head -40
  echo

  echo "===== 3. 判定是否可启动 ====="
  busy=0
  if [ -n "$IX" ]; then
    for g in 0 1; do
      used=$(timeout 10 "$IX" --query-gpu=memory.used --format=csv,noheader,nounits -i "$g" 2>/dev/null | tr -d ' \r\n')
      if [[ "$used" =~ ^[0-9]+$ ]] && [ "$used" -gt 200 ]; then
        echo "gpu$g 已被占用 ${used} MiB"
        busy=1
      fi
    done
  fi
  if ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' >/dev/null; then echo "端口被占用"; busy=1; fi
  if pgrep -f 'qwen3-8b-w8a8' >/dev/null 2>&1; then echo "存在 qwen3-8b-w8a8 进程"; busy=1; fi
  if [ "$(docker inspect -f '{{.State.Running}}' "$CT" 2>/dev/null)" != "true" ]; then
    echo "容器未运行，尝试 docker start"
    docker start "$CT" >/dev/null 2>&1 && sleep 5 || true
  fi
  if [ "$busy" -ne 0 ]; then
    echo "ABORT: GPU/端口不空闲，不启动重采"
  else
    echo "OK: GPU 0/1 空闲，可启动"
    RERUN=1
  fi
  echo

  if [ "$RERUN" -eq 1 ]; then
    echo "===== 4. 旧目录挪到 _bad/ ====="
    docker exec "$CT" bash -lc "
      d=$P/vllmBench-tp2-final/tp2-torch-base128_20261228_103121
      if [ -d \"\$d\" ]; then
        mkdir -p $P/vllmBench-tp2-final/_bad
        mv \"\$d\" $P/vllmBench-tp2-final/_bad/tp2-torch-base128_20261228_103121_gpu_contention
        echo moved
      else
        echo '旧目录不存在，跳过'
      fi
    " 2>&1
    echo

    echo "===== 5. 后台启动 base torch 128/128 ====="
    docker exec "$CT" bash -lc "
      unset PYTHONPATH PYTHONHOME
      cd $P
      printf '128 128\\n' > $P/case_only_128_128.txt
      STAMP=\$(date +%Y%m%d_%H%M%S)
      LOG=$P/torch_base128_235_\$STAMP.log
      echo log=\$LOG
      nohup env PREFIX=/home/z00992651/opt/corex311 GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \
        CASES_FILE=$P/case_only_128_128.txt TEST_ID=tp2-torch-base128_\$STAMP \
        bash $P/vllmBench_lite_torch_base_tp2.sh > \$LOG 2>&1 &
      echo started pid=\$!
    " 2>&1
    sleep 55
    echo "-- 日志 --"
    docker exec "$CT" bash -lc "ls -t $P/torch_base128_235_*.log 2>/dev/null | head -1 | xargs -r tail -12" 2>&1
    echo "-- 进程 --"
    docker exec "$CT" bash -lc "
      pgrep -af 'vllmBench_lite_torch_base_tp2' | grep -v pgrep | head -3 || echo '无脚本进程'
      for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
    " 2>&1
    echo "-- 运行中 ixsmi 采样 --"
    if [ -n "$IX" ]; then
      timeout 15 "$IX" 2>&1 | grep -E 'MiB /|GPU +PID|No running|[0-9]+ +[0-9]+.*MiB' | head -20
    fi
    echo
    echo "### 完成：235 TP2 base torch 128/128 已重采启动（约 8-10 分钟）"
  else
    echo "### 未启动：预检未通过，待空闲后重跑"
    echo
  fi
} 2>&1 | tee "$OUT"
