#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉失败链 → 软链接临时 corex root 重编 x86 0.4.0-compat so → 验证 → 重启串行 base→opt。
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
  echo "### 写入：停失败链 + 重编 so + 重启串行 base→opt"

  echo
  echo "===== 1. 停掉本次失败链（只停自己的 tp2 进程） ====="
  docker exec corex5-py311 bash -lc "pkill -f tp2_chain_run.sh; pkill -f 'vllmBench_lite_final_.*_tp2'; pkill -f 'vllm.entrypoints.openai.api_server.*qwen3-8b-w8a8'; sleep 2; pgrep -af 'tp2_chain|vllmBench_lite_final_.*_tp2|api_server.*qwen3-8b' | grep -v pgrep || echo '已清空'" 2>&1 | tail -4

  echo
  echo "===== 2. 看 corex 目录实际文件 ====="
  ls -la /usr/local/corex-5.0.0/lib64/libcudart* 2>&1 | head -5
  ls -ld /usr/local/corex-5.0.0/include 2>&1
  ls /usr/local/corex-5.0.0/include/cuda_runtime_api.h 2>&1
  ls -la /usr/local/corex/lib64/libcudart* 2>&1 | head -5

  echo
  echo "===== 3. 建临时 corex root（软链接）并重编 ====="
  RT=$(ls /usr/local/corex-5.0.0/lib64/libcudart.so.10.2* /usr/local/corex/lib64/libcudart.so.10.2* 2>/dev/null | head -1)
  echo "RT=$RT"
  rm -rf /tmp/corexroot
  mkdir -p /tmp/corexroot/lib64
  ln -sf "$RT" /tmp/corexroot/lib64/libcudart.so.10.2
  ln -sf /usr/local/corex-5.0.0/include /tmp/corexroot/include
  ls -la /tmp/corexroot/lib64/ /tmp/corexroot/include/cuda_runtime_api.h
  cp -f "$D/lh_common.py" "$D/csrc_040/lh_common.py"
  python3 "$D/csrc_040/build_corex.py" --corex-root /tmp/corexroot --out "$D/liblitehost.so" 2>&1 | tail -12

  echo
  echo "===== 4. 校验新 so ====="
  strings "$D/liblitehost.so" | grep -E '^0\.[0-9]+\.[0-9]+' | head -2
  sha256sum "$D/liblitehost.so"
  python3 -c "import json;b=json.load(open('$D/liblitehost.build.json'));print('build.json:',b.get('version'),b.get('library_sha256')[:16])"
  nm -D --defined-only "$D/liblitehost.so" | awk '{print $3}' | sort | tr '\n' ' '; echo
  echo "--- 容器内 LD_PRELOAD 验证（期望 version=0.4.0-compat abi=1）---"
  docker exec corex5-py311 bash -lc "LD_PRELOAD=$D/liblitehost.so /opt/corex311/bin/python3 -c \"import ctypes;l=ctypes.PyDLL(None);l.litehost_build_version.restype=ctypes.c_char_p;print('version=',l.litehost_build_version().decode(),'abi=',l.litehost_abi_version())\"" 2>&1 | tail -3

  echo
  echo "===== 5. 清理失败的空目录 ====="
  for d in "$D"/vllmBench-tp2/tp2-*; do
    [ -d "$d" ] || continue
    if [ -f "$d/summary.csv" ] || [ -f "$d/litehost/bs8_in128_out128/case.json" ]; then
      echo "保留(有数据): $(basename "$d")"
    else
      echo "删除(无数据): $(basename "$d")"
      rm -rf "$d"
    fi
  done
  ls -la "$D/vllmBench-tp2/" 2>/dev/null

  echo
  echo "===== 6. 后台串行 base → opt ====="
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
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
