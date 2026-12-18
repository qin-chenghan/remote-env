#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。回退未生效的 amd_pstate=active（从 EFI grub.cfg 去掉，不重启）；然后后台启动 TP2 base 9case。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
GRUB=/boot/efi/EFI/openEuler/grub.cfg
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_base_run.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：回退 amd_pstate（grub 去掉，不重启）+ 启动 TP2 base 9case"

  echo
  echo "===== 1. 回退 amd_pstate=active ====="
  for f in "$GRUB" /boot/grub2/grub.cfg; do
    [ -f "$f" ] || continue
    echo "--- $f ---"
    if grep -q "amd_pstate=active" "$f"; then
      cp -a "$f" "$f.bak-$TS"
      echo "backup: $f.bak-$TS"
      python3 -c 'import sys; p=sys.argv[1]; s=open(p).read(); n=s.count(" amd_pstate=active"); open(p,"w").write(s.replace(" amd_pstate=active","")); print("removed amd_pstate occurrences:", n)' "$f"
    else
      echo "(无 amd_pstate=active)"
    fi
    echo "--- after ($f) ---"
    grep -n "disable_acs_redir\|amd_pstate" "$f" | head -4
  done
  echo "(当前 boot 的 /proc/cmdline 仍含 amd_pstate=active，内核未启用该驱动、无害；下次重启后消失)"
  cat /proc/cmdline

  echo
  echo "===== 2. 启动前检查 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: avg=%.0f min=%.0f max=%.0f MHz\n", s/n, mn, mx}'
  for d in 82:00.0 e2:00.0; do echo -n "$d: "; lspci -vvv -s $d 2>/dev/null | grep -i ACSCtl | sed 's/^[[:space:]]*//'; done
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server|bench serve' | grep -v pgrep | head -3 || echo "无采集进程"
  ls -la /home/models/qwen3-8b-w8a8/model.safetensors

  echo
  echo "===== 3. 后台启动 TP2 base 9case ====="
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
