#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。修复 V1 构建：直接 cd /pgo/v1/obj 跑 make build_all + altinstall（configure/gcda 已就绪）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
B=/home/qch/scripts/pgo-build/pgo_v1_build_fix.sh
L=/home/qch/scripts/pgo-build/pgo_v1_build.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修复 V1 构建（cd 到 obj 再 make）"

  echo
  echo "===== 1. 确认 V1 obj 状态 ====="
  docker exec "$CT" bash -lc '
    ls /pgo/v1/obj/Makefile >/dev/null && echo "Makefile 存在"
    echo "gcda in v1/obj: $(find /pgo/v1/obj -name "*.gcda" | wc -l)"
  '

  echo
  echo "===== 2. 写修复脚本 -> $B ====="
  cat > "$B" <<'EOS'
#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
OBJ=/pgo/v1/obj
PREFIX=/opt/cpython-vllm/V1
JOBS=${JOBS:-64}
cd "$OBJ"
echo "[$(date '+%F %T')] make build_all -j$JOBS ..."
make -j"$JOBS" build_all > /pgo/v1_make.log 2>&1
echo "[$(date '+%F %T')] make altinstall ..."
make altinstall > /pgo/v1_install.log 2>&1
echo "[$(date '+%F %T')] verify..."
"$PREFIX/bin/python3.11" -V
"$PREFIX/bin/python3.11" -c 'import sysconfig; print("CFLAGS_NODIST:", sysconfig.get_config_var("PY_CFLAGS_NODIST"))'
nm -D "$PREFIX/lib/libpython3.11.so.1.0" 2>/dev/null | grep -E '_PyPGO_' || echo "no _PyPGO_ (good)"
echo "[$(date '+%F %T')] V1 DONE"
EOS
  chmod +x "$B"

  echo
  echo "===== 3. 后台重跑 V1 构建 ====="
  : > "$L"
  docker exec -d "$CT" bash -lc "bash $B > $L 2>&1"
  sleep 12
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'make|gcc|pgo_v1' | head -4"
  echo "-- 日志头 --"; tail -10 "$L" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
