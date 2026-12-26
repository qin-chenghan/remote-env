#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。串行复测 1024/1024 单 case：
#   怀疑 12-25 的 litehost base/opt 并行采集互相干扰，把 950 的 T 抬了 ~3%；
#   而 torch 采集（串行）只差 +0.5%。这里按原配置改成串行跑 base -> opt 各一个 case。
#   base: GPU 0,1 / CPU 0-95 / 端口 8848；opt: GPU 2,3 / CPU 192-287 / 端口 8849（先后执行，不同时跑）。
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
  echo "### 写入：串行复测 235 TP2 litehost 1024/1024（base 后再 opt）"
  echo

  echo "===== 1. 预检 ====="
  docker exec "$CT" bash -lc "
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done
    echo '-- 脚本 --'; ls -la $P/vllmBench_lite_base_tp2.sh $P/vllmBench_lite_opt_tp2.sh
  " 2>&1
  echo

  echo "===== 2. 开始串行链（后台） ====="
  docker exec "$CT" bash -lc "
    cd $P
    printf '1024 1024\\n' > $P/case_only_1024.txt
    cat > $P/chain_235_serial_check.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
P=/home/qch/scripts/litehost_perf
LOG=\$P/chain_235_serial_check_\$(date +%Y%m%d_%H%M%S).log
: > \"\$LOG\"
log() { echo \"\$(date '+%F %T') \$*\" | tee -a \"\$LOG\"; }
wait_port() { for i in \$(seq 1 60); do ss -ltn 2>/dev/null | grep -qE ':(8848|8849)[[:space:]]' || return 0; sleep 10; done; return 1; }
log 'START base (serial)'
TEST_ID=serial-base_1024_\$(date +%Y%m%d_%H%M%S) GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \
  CASES_FILE=\$P/case_only_1024.txt bash \$P/vllmBench_lite_base_tp2.sh >> \"\$LOG\" 2>&1
log \"END base rc=\$?\"
sleep 60
log 'START opt (serial)'
TEST_ID=serial-opt_1024_\$(date +%Y%m%d_%H%M%S) GPU_LIST=2,3 CPU_RANGE=192-287 PORT=8849 \
  CASES_FILE=\$P/case_only_1024.txt bash \$P/vllmBench_lite_opt_tp2.sh >> \"\$LOG\" 2>&1
log \"END opt rc=\$?\"
log 'ALL DONE'
EOS
    chmod +x $P/chain_235_serial_check.sh
    nohup bash $P/chain_235_serial_check.sh > $P/chain_235_serial_check_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 25
  docker exec "$CT" bash -lc "ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -1 | xargs -r tail -8" 2>&1
  echo
  echo "### 完成：串行复测已后台启动（预计 15 分钟内）"
} 2>&1 | tee "$OUT"
