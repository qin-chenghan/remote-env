#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入（仅 /home/qch/moe-offload）。宿主 /opt/python311 能跑但缺 libhwloc.so.15；
#   先找宿主的 libhwloc，找不到就从已退出容器 cpu_moe 里 docker cp（不启动容器）到
#   /home/qch/moe-offload/hostlib，然后用 LD_LIBRARY_PATH 加载 _kernels 并跑鲁棒性检查。
#   全程不启动容器、不占 NPU。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"
PY311=/opt/python311/bin/python3.11
LIBDIR="$WORK/hostlib"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 宿主跑 CPU-only 鲁棒性检查（补 libhwloc 后）"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/cpu_only_bench.py" "$SRC/robust_bench.sh" "$WORK/"
  chmod +x "$WORK/robust_bench.sh"
  python3 -c "import ast; ast.parse(open('$WORK/cpu_only_bench.py').read()); print('syntax ok')"

  echo
  echo "== 2. 找宿主 libhwloc =="
  mkdir -p "$LIBDIR"
  found=""
  for d in /usr/lib64 /usr/lib /usr/local/lib /usr/local/lib64 /opt /home/qch; do
    hit=$(find "$d" -maxdepth 4 -name 'libhwloc.so*' 2>/dev/null | head -3)
    [[ -n "$hit" ]] && { echo "$hit"; found=1; }
  done
  [[ -n "$found" ]] || echo "(宿主未找到 libhwloc.so*)"

  echo
  echo "== 3. 从已退出容器 cpu_moe 复制 libhwloc（docker cp，不启动容器） =="
  if [[ -z "$found" ]]; then
    for p in /usr/lib/x86_64-linux-gnu/libhwloc.so.15 /usr/lib64/libhwloc.so.15 /usr/lib/x86_64-linux-gnu/libhwloc.so.5; do
      if timeout 30 docker cp "cpu_moe:$p" "$LIBDIR/" 2>/dev/null; then echo "copied $p"; break; fi
    done
    ls -la "$LIBDIR" 2>&1 | head -6
  fi

  echo
  echo "== 4. 加载 _kernels（LD_LIBRARY_PATH 带 hostlib） =="
  LDP="$LIBDIR"
  # 若宿主的 libhwloc 在别处，把目录也加入
  extra=$(find /usr/lib64 /usr/lib /usr/local/lib /usr/local/lib64 /opt /home/qch -maxdepth 4 -name 'libhwloc.so*' 2>/dev/null | head -1)
  [[ -n "$extra" ]] && LDP="$(dirname "$extra"):$LDP"
  LD_LIBRARY_PATH="$LDP:${LD_LIBRARY_PATH:-}" PYTHONPATH="$WORK/work_cpu_only/package" \
    timeout 60 "$PY311" -c "import cpu_moe_compute._kernels as k; print('import ok', k)" 2>&1 | tail -3
  load_rc=${PIPESTATUS[0]}
  echo "load_rc=$load_rc"

  if [[ "$load_rc" == 0 ]]; then
    echo
    echo "== 5. 鲁棒性检查（ref vs a7，宿主，不碰 NPU） =="
    cd "$WORK" && LD_LIBRARY_PATH="$LDP:${LD_LIBRARY_PATH:-}" PY="$PY311" timeout 1800 bash robust_bench.sh 2>&1 \
      | grep -E "^====|^---|event|Error|Traceback|error|us/expert|perf|expert_ids" | head -200
    echo "robust_rc=${PIPESTATUS[0]}"
  else
    echo
    echo "!! 仍无法加载 _kernels（见上），停止"
  fi

  echo
  echo "### 完成：宿主 CPU-only 鲁棒性检查（补 libhwloc 后）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
