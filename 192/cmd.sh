#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。用 0.4.0-compat 源码重编 192 x86 liblitehost.so（修 worker 版本校验失败）；后台串行跑 TP2 base → opt 9case。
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
  echo "### 写入：重编 x86 liblitehost.so(0.4.0-compat) + 串行 base→opt 9case"

  echo
  echo "===== 1. 现状 ====="
  echo "--- so 版本字符串 / build.json ---"
  strings "$D/liblitehost.so" 2>/dev/null | grep -E '^0\.[0-9]+\.[0-9]+' | head -2
  python3 -c "import json;b=json.load(open('$D/liblitehost.build.json'));print('build.json:',b.get('version'),b.get('library_sha256')[:16])" 2>/dev/null
  sha256sum "$D/liblitehost.so" | cut -c1-16
  grep -n "^VERSION" "$D/lh_common.py"
  ls /usr/local/corex /usr/local/corex-5.0.0 2>/dev/null | head -6
  which gcc g++ make cc c++ 2>/dev/null

  echo
  echo "===== 2. 备份 + 放入 0.4.0-compat C 源码 ====="
  cp -a "$D/liblitehost.so" "$D/liblitehost.so.bak-$TS"
  cp -a "$D/liblitehost.build.json" "$D/liblitehost.build.json.bak-$TS"
  echo "backup: $D/liblitehost.so.bak-$TS"
  mkdir -p "$D/csrc_040"
  cp -f "$DIR/tp2/csrc/litehost.c" "$DIR/tp2/csrc/litehost_internal.h" "$DIR/tp2/csrc/build_corex.py" "$DIR/tp2/csrc/Makefile" "$D/csrc_040/"
  sha256sum "$D/csrc_040/"*
  grep -n "litehost_build_version" "$D/csrc_040/litehost.c"

  echo
  echo "===== 3. 编译 x86 liblitehost.so ====="
  COREX_ROOT=/usr/local/corex
  [ -f "$COREX_ROOT/lib64/libcudart.so.10.2" ] || COREX_ROOT=/usr/local/corex-5.0.0
  echo "COREX_ROOT=$COREX_ROOT"
  cp -f "$D/lh_common.py" "$D/csrc_040/lh_common.py"
  python3 "$D/csrc_040/build_corex.py" --corex-root "$COREX_ROOT" --out "$D/liblitehost.so" 2>&1 | tail -15

  echo
  echo "===== 4. 校验新 so ====="
  strings "$D/liblitehost.so" | grep -E '^0\.[0-9]+\.[0-9]+' | head -2
  sha256sum "$D/liblitehost.so"
  python3 -c "import json;b=json.load(open('$D/liblitehost.build.json'));print('build.json:',b.get('version'),b.get('library_sha256')[:16])"
  nm -D --defined-only "$D/liblitehost.so" | awk '{print $3}' | sort | tr '\n' ' '; echo
  echo "--- 容器内加载验证（应打印 0.4.0-compat / abi=1）---"
  docker exec corex5-py311 bash -lc "LD_PRELOAD=$D/liblitehost.so /opt/corex311/bin/python3 -c \"import ctypes;l=ctypes.PyDLL(None);l.litehost_build_version.restype=ctypes.c_char_p;print('version=',l.litehost_build_version().decode(),'abi=',l.litehost_abi_version())\"" 2>&1 | tail -3

  echo
  echo "===== 5. CPU / GPU 状态 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++} END{if(n)printf "cpu64-127 avg=%.0f MHz\n", s/n}'
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server' | grep -v pgrep | head -3 || echo "无采集进程"

  echo
  echo "===== 6. 后台串行启动 base → opt 9case ====="
  if pgrep -f 'tp2_chain_run.sh|vllmBench_lite_final_.*_tp2' >/dev/null 2>&1; then
    echo "已有 TP2 在跑，跳过"
  else
    cat > "$D/tp2_chain_run.sh" <<'CHAIN'
#!/usr/bin/env bash
# 串行：先 base 9case，结束后再 opt 9case；同一 8848 端口不能并行
set -u
D=/home/qch/scripts/litehost_perf
TS=$(date +%Y%m%d_%H%M%S)
cd "$D"
echo "[$(date '+%F %T')] ==== base 开始 TEST_ID=tp2-base_$TS ===="
TEST_ID="tp2-base_$TS" bash ./vllmBench_lite_final_base_tp2.sh
echo "[$(date '+%F %T')] ==== base 结束 rc=$? ===="
sleep 30
TS2=$(date +%Y%m%d_%H%M%S)
echo "[$(date '+%F %T')] ==== opt 开始 TEST_ID=tp2-opt_$TS2 ===="
TEST_ID="tp2-opt_$TS2" bash ./vllmBench_lite_final_opt_tp2.sh
echo "[$(date '+%F %T')] ==== opt 结束 rc=$? ===="
CHAIN
    chmod +x "$D/tp2_chain_run.sh"
    : > "$LOG"
    docker exec -d corex5-py311 bash -lc "cd $D && bash ./tp2_chain_run.sh > $LOG 2>&1"
    sleep 15
    echo "-- 进程 --"
    docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2|api_server' | grep -v pgrep | head -6"
    echo "-- 日志头 --"
    tail -15 "$LOG" 2>/dev/null
    echo "进度: docker exec corex5-py311 bash -lc 'tail -f $LOG'"
    echo "结果: $D/vllmBench-tp2/"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
