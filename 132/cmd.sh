#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入（仅 /home/qch/moe-offload 下的测试脚本）。鲁棒性检查：
#   同一内核（ref vs a7/vpermw 变体）换随机专家集 / 不同层 / 更多专家与 token，
#   确认 1.38x 优化不依赖固定 6 个专家。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 内核鲁棒性检查（随机专家集/不同层/多专家）"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/cpu_only_bench.py" "$SRC/robust_bench.sh" "$WORK/"
  chmod +x "$WORK/robust_bench.sh"
  python3 -c "import ast; ast.parse(open('$WORK/cpu_only_bench.py').read()); print('syntax ok')"

  echo
  echo "== 2. 确认构建产物存在（ref 与 a7） =="
  ls -la "$WORK/work_cpu_only/package/cpu_moe_compute/_kernels"*.so 2>&1 | head -2
  ls -la "$WORK/work_a7/package/cpu_moe_compute/_kernels"*.so 2>&1 | head -2
  ls -la "$WORK/work_a7/package/cpu_moe_compute/_kernels"*.so >/dev/null 2>&1 || echo "(work_a7 不存在，跳过 variant 对比；只用 ref 跑)"

  echo
  echo "== 3. 鲁棒性检查（ref vs a7） =="
  if [[ -f "$WORK/work_a7/package/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so" ]]; then
    timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash robust_bench.sh' 2>&1 | grep -E "^====|^---|event|Error|Traceback|error" | head -120
  else
    timeout 900 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && VAR=/home/qch/moe-offload/work_cpu_only/package bash robust_bench.sh' 2>&1 | grep -E "^====|^---|event|Error|Traceback|error" | head -120
  fi
  echo "robust_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：鲁棒性检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
