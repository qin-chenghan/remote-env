#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在容器 corex5-py311 里用 0.4.0-compat 源码重编 x86 liblitehost.so → 验证 → 串行 base→opt 9case。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_chain_run.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：容器内重编 x86 liblitehost.so(0.4.0-compat) + 重启串行 base→opt"

  echo
  echo "===== 1. 现状 ====="
  strings "$D/liblitehost.so" | grep -E '^0\.[0-9]+\.[0-9]+' | head -2
  python3 -c "import json;b=json.load(open('$D/liblitehost.build.json'));print('build.json:',b.get('version'),b.get('library_sha256')[:16])" 2>/dev/null
  sha256sum "$D/liblitehost.so" | cut -c1-16

  echo
  echo "===== 2. 备份旧 so/build.json ====="
  cp -a "$D/liblitehost.so" "$D/liblitehost.so.bak-$TS"
  cp -a "$D/liblitehost.build.json" "$D/liblitehost.build.json.bak-$TS"
  echo "backup: $D/liblitehost.so.bak-$TS"

  echo
  echo "===== 3. 容器内重编（corex root=/usr/local/corex-5.0.0） ====="
  docker exec corex5-py311 bash -lc "cd $D/csrc_040 && cp -f $D/lh_common.py . && /opt/corex311/bin/python3 build_corex.py --corex-root /usr/local/corex-5.0.0 --out $D/liblitehost.so" 2>&1 | tail -12

  echo
  echo "===== 4. 校验新 so ====="
  strings "$D/liblitehost.so" | grep -E '^0\.[0-9]+\.[0-9]+' | head -2
  sha256sum "$D/liblitehost.so"
  python3 -c "import json;b=json.load(open('$D/liblitehost.build.json'));print('build.json:',b.get('version'),b.get('library_sha256')[:16])"
  nm -D --defined-only "$D/liblitehost.so" | awk '{print $3}' | sort | tr '\n' ' '; echo
  echo "--- 容器内 LD_PRELOAD 验证（期望 version=0.4.0-compat abi=1）---"
  docker exec corex5-py311 bash -lc "LD_PRELOAD=$D/liblitehost.so /opt/corex311/bin/python3 -c \"import ctypes;l=ctypes.PyDLL(None);l.litehost_build_version.restype=ctypes.c_char_p;print('version=',l.litehost_build_version().decode(),'abi=',l.litehost_abi_version())\"" 2>&1 | tail -3

  echo
  echo "===== 5. 启动前检查 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++} END{if(n)printf "cpu64-127 avg=%.0f MHz\n", s/n}'
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2|api_server' | grep -v pgrep | head -3 || echo "无采集进程"

  echo
  echo "===== 6. 后台串行 base → opt 9case ====="
  if pgrep -f 'tp2_chain_run.sh|vllmBench_lite_final_.*_tp2' >/dev/null 2>&1; then
    echo "仍有 TP2 在跑，跳过启动"
  else
    : > "$LOG"
    docker exec -d corex5-py311 bash -lc "cd $D && bash ./tp2_chain_run.sh > $LOG 2>&1"
    sleep 15
    echo "-- 进程 --"
    docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2|api_server' | grep -v pgrep | head -6"
    echo "-- 日志头 --"
    tail -12 "$LOG" 2>/dev/null
    echo "进度: docker exec corex5-py311 bash -lc 'tail -f $LOG'"
    echo "结果: $D/vllmBench-tp2/"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
