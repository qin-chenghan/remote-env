#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。查 amd_pstate 未加载原因；确认 3.1GHz/ACS；后台启动 TP2 base 9case。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_base_run.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：查 amd_pstate 原因 + 启动 TP2 base 9case"

  echo
  echo "===== 1. amd_pstate 未加载原因（只读） ====="
  echo "--- kernel config ---"
  grep -iE "AMD_PSTATE|CPPC|X86_ACPI_CPUFREQ" /boot/config-$(uname -r) 2>/dev/null | head -10
  echo "--- dmesg pstate ---"
  dmesg 2>/dev/null | grep -iE "pstate|cppc" | head -10
  echo "--- lscpu cppc ---"
  lscpu 2>/dev/null | grep -iE "cppc|pstate" | head -3
  echo "--- amd_pstate 目录 ---"
  ls /sys/devices/system/cpu/amd_pstate/ 2>/dev/null || echo "(无 amd_pstate 目录)"
  echo "--- acpi _CPC ---"
  ls /sys/devices/system/cpu/cpu64/acpi_cppc 2>/dev/null | head -3 || echo "(无 acpi_cppc)"

  echo
  echo "===== 2. 当前 CPU / ACS 状态 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: avg=%.0f min=%.0f max=%.0f MHz\n", s/n, mn, mx}'
  for d in 82:00.0 e2:00.0; do echo -n "$d: "; lspci -vvv -s $d 2>/dev/null | grep -i ACSCtl | sed 's/^[[:space:]]*//'; done

  echo
  echo "===== 3. 启动前检查 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server|bench serve' | grep -v pgrep | head -3 || echo "无采集进程"
  ls -la /home/models/qwen3-8b-w8a8/model.safetensors

  echo
  echo "===== 4. 后台启动 TP2 base 9case ====="
  if pgrep -f 'vllmBench_lite_final_base_tp2' >/dev/null 2>&1; then
    echo "已有 TP2 base 在跑，跳过"
  else
    TID="tp2-base_$(date +%Y%m%d_%H%M%S)"
    echo "TEST_ID=$TID"
    : > "$LOG"
    docker exec -d corex5-py311 bash -lc "cd $D && TEST_ID=$TID bash ./vllmBench_lite_final_base_tp2.sh > $LOG 2>&1"
    sleep 12
    echo "-- 进程 --"
    docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_base_tp2|api_server' | grep -v pgrep | head -4"
    echo "-- 日志头 --"
    tail -12 "$LOG" 2>/dev/null
    echo "进度: docker exec corex5-py311 bash -lc 'tail -f $LOG'"
    echo "结果: $D/vllmBench-tp2/$TID/"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
