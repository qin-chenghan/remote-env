#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入（仅 /home/qch/moe-offload）。宿主上 /opt/python311/bin/python3.11 存在，
#   先验证它能否加载 _kernels（cpython-311 扩展），能就直接在宿主跑鲁棒性检查，
#   不启动/不占用 cpu_moe 容器与 NPU。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"
PY311=/opt/python311/bin/python3.11

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 宿主直接跑 CPU-only 鲁棒性检查（/opt/python311）"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/cpu_only_bench.py" "$SRC/robust_bench.sh" "$WORK/"
  chmod +x "$WORK/robust_bench.sh"
  python3 -c "import ast; ast.parse(open('$WORK/cpu_only_bench.py').read()); print('syntax ok')"

  echo
  echo "== 2. /opt/python311 版本与依赖 =="
  "$PY311" -V 2>&1
  "$PY311" -c "import numpy; print('numpy', numpy.__version__)" 2>&1 | tail -2

  echo
  echo "== 3. 加载 _kernels（不初始化 NPU） =="
  PYTHONPATH="$WORK/work_cpu_only/package" timeout 60 "$PY311" -c "import cpu_moe_compute._kernels as k; print('import ok', k)" 2>&1 | tail -3
  load_rc=${PIPESTATUS[0]}
  echo "load_rc=$load_rc"

  if [[ "$load_rc" == 0 ]]; then
    echo
    echo "== 4. 鲁棒性检查（ref vs a7，宿主，不碰 NPU） =="
    cd "$WORK" && PY="$PY311" timeout 1800 bash robust_bench.sh 2>&1 | grep -E "^====|^---|event|Error|Traceback|error|us/expert|perf" | head -160
    echo "robust_rc=${PIPESTATUS[0]}"
  else
    echo
    echo "!! 宿主 python311 无法加载 _kernels，停止（需要另找解释器或恢复容器）"
  fi

  echo
  echo "### 完成：宿主 CPU-only 鲁棒性检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
