#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。在 /home/qch 下部署 litehost_perf（aarch64 工具包 + base 脚本），跑冒烟验证。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
P=$H/scripts/litehost_perf
SRC="$DIR/payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署 litehost_perf 到 /home/qch/scripts/litehost_perf + 冒烟"
  echo

  echo "===== 1. 检查 payload 与目标环境 ====="
  ls -la "$SRC" 2>/dev/null | head -20
  echo "-- payload liblitehost.so 架构 --"
  file "$SRC/litehost_toolkit/liblitehost.so" 2>/dev/null
  echo "-- 目标容器 python/venv --"
  docker exec corex5-v0.23.0 bash -lc 'ls /home/z00992651/opt/corex311/bin/python* 2>/dev/null; echo; cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo "no itr_multi_compute_engine"'
  echo "-- 容器内 gcc --"
  docker exec corex5-v0.23.0 bash -lc 'which gcc g++ make; gcc --version 2>/dev/null | head -1'
  echo "-- GPU 占用预检 --"
  ixsmi 2>/dev/null | grep -E "MiB /|GPU " | head -12

  echo
  echo "===== 2. 部署 litehost_perf 到 $P ====="
  mkdir -p "$H/scripts"
  if [[ -e "$P" ]]; then
    echo "已存在 $P，先备份为 ${P}.bak-$(date +%H%M%S)"
    mv "$P" "${P}.bak-$(date +%H%M%S)"
  fi
  cp -a "$SRC/litehost_toolkit" "$P"
  cp -f "$SRC/vllmBench_lite_base_235.sh" "$P/vllmBench_lite_base.sh"
  cp -f "$SRC/vllmBench_lite_base_235.sh" "$P/vllmBench_lite_base_235.sh"
  chmod +x "$P/vllmBench_lite_base.sh"
  echo "-- 文件清单 --"
  ls -la "$P" | head -30
  echo "-- SHA256SUMS 校验（liblitehost.so / lhctl.py 等）--"
  (cd "$P" && sha256sum -c SHA256SUMS 2>&1 | tail -10) || true
  echo "-- liblitehost.so 架构 --"
  file "$P/liblitehost.so"
  echo "-- 与 lhctl.py 期望的 library_sha256 对比 --"
  grep library_sha256 "$P/liblitehost.build.json"
  sha256sum "$P/liblitehost.so"

  echo
  echo "===== 3. 容器内 dry-run ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export HOST_DRY_RUN=1
    bash ./vllmBench_lite_base.sh
  " 2>&1 | tail -40

  echo
  echo "===== 4. 容器内冒烟（128/128，单 case） ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export TEST_ID=smoke-base_$(date +%Y%m%d_%H%M%S)
    export CASES_FILE=/home/qch/scripts/litehost_perf/cases_smoke.txt
    export CASE_INTERVAL=10
    echo '128 128' > \$CASES_FILE
    bash ./vllmBench_lite_base.sh
  " 2>&1 | tail -60
  echo "smoke_rc=$?"

  echo
  echo "### 完成：235 litehost_perf 部署与冒烟"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
