#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。
#   上次串行复测失败原因：链脚本没 unset PYTHONPATH/PYTHONHOME，base（py3.11 venv）
#   导入了容器 py3.12 的 torch 导致 ImportError。这里在链脚本里加 unset，
#   并把 base 失败改成 abort（不再继续跑 opt）。
#   串行：base(GPU0,1/CPU0-95/8848) -> sleep 60 -> opt(GPU2,3/CPU192-287/8849)，
#   只跑 1024/1024 单 case。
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

  echo "===== 1. 预检（清残留 / 端口 / GPU / 脚本） ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_serial_check|vllmBench_lite_.*_tp2' | grep -v pgrep | head -5 || echo '无链进程'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
    ls -l $P/vllmBench_lite_base_tp2.sh $P/vllmBench_lite_opt_tp2.sh $P/procutil.py 2>&1
    ls -l /home/z00992651/opt/corex311/bin/python3 /home/qch/opt/corex311-cpython-vllm/bin/python3 2>&1
  " 2>&1
  echo

  echo "===== 2. 部署并启动串行链（后台） ====="
  docker exec "$CT" bash -lc "
    cd $P
    rm -rf $P/vllmBench-tp2/serial-base_1024_* $P/vllmBench-tp2/serial-opt_1024_* 2>/dev/null || true
    printf '1024 1024\\n' > $P/case_only_1024.txt
    cat > $P/chain_235_serial_check.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
unset PYTHONPATH PYTHONHOME
P=/home/qch/scripts/litehost_perf
LOG=\$P/chain_235_serial_check_\$(date +%Y%m%d_%H%M%S).log
: > \"\$LOG\"
log() { echo \"\$(date '+%F %T') \$*\" | tee -a \"\$LOG\"; }
log 'START base (serial)'
TEST_ID=serial-base_1024_\$(date +%Y%m%d_%H%M%S) GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \\
  CASES_FILE=\$P/case_only_1024.txt bash \$P/vllmBench_lite_base_tp2.sh >> \"\$LOG\" 2>&1
rcb=\$?
log \"END base rc=\$rcb\"
if (( rcb != 0 )); then log 'ABORT: base 失败，不跑 opt'; exit 1; fi
sleep 60
log 'START opt (serial)'
TEST_ID=serial-opt_1024_\$(date +%Y%m%d_%H%M%S) GPU_LIST=2,3 CPU_RANGE=192-287 PORT=8849 \\
  CASES_FILE=\$P/case_only_1024.txt bash \$P/vllmBench_lite_opt_tp2.sh >> \"\$LOG\" 2>&1
rco=\$?
log \"END opt rc=\$rco\"
log 'ALL DONE'
EOS
    chmod +x $P/chain_235_serial_check.sh
    bash -n $P/chain_235_serial_check.sh && echo 'chain syntax OK'
    nohup bash $P/chain_235_serial_check.sh > $P/chain_235_serial_check_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 45
  echo "-- 链日志 --"
  docker exec "$CT" bash -lc "ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -1 | xargs -r tail -12" 2>&1
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_serial_check|vllmBench_lite_.*_tp2' | grep -v pgrep | head -5 || true
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
  " 2>&1
  echo
  echo "### 完成：串行复测已启动（修复 PYTHONPATH 后；约 10 分钟）"
} 2>&1 | tee "$OUT"
