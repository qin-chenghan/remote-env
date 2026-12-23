#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。修 V1 脚本 cwd bug（cd $OBJ 后 make）并在已有 obj 上后台跑 make build_all + altinstall。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PGO=/home/qch/pgo
OBJ=$PGO/v1/obj
PREFIX=/home/qch/opt/cpython-vllm/V1

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 V1 脚本 + 续跑 make build_all/altinstall"
  echo

  echo "===== 1. 更新脚本 ====="
  cp -f "$DIR/pgo/pgo_v1_build.sh" "$PGO/pgo_v1_build.sh"
  chmod +x "$PGO/pgo_v1_build.sh"
  grep -n 'cd "\$OBJ"' "$PGO/pgo_v1_build.sh"
  bash -n "$PGO/pgo_v1_build.sh" && echo "syntax OK"

  echo
  echo "===== 2. obj 现状（configure/Makefile/gcda） ====="
  docker exec $CT bash -lc "
    ls -la $OBJ/Makefile 2>/dev/null | head -2
    echo \"gcda in obj: \$(find $OBJ -name '*.gcda' | wc -l)\"
    grep -n '^CFLAGS_NODIST\|^LDFLAGS_NODIST' $OBJ/Makefile | head -4
  "

  echo
  echo "===== 3. 后台续跑 make（在 $OBJ 内） ====="
  docker exec -d $CT bash -lc "
    cd $OBJ
    export JOBS=\$(nproc)
    nohup bash -c 'set -e; echo \"[\$(date +\"%F %T\")] make build_all -j\$JOBS\"; make -j\$JOBS build_all > $PGO/v1_make.log 2>&1; echo \"[\$(date +\"%F %T\")] make altinstall\"; make altinstall > $PGO/v1_install.log 2>&1; echo \"[\$(date +\"%F %T\")] verify\"; $PREFIX/bin/python3.11 -V; $PREFIX/bin/python3.11 -c \"import sysconfig; print(\\\"CFLAGS_NODIST:\\\", sysconfig.get_config_var(\\\"PY_CFLAGS_NODIST\\\"))\"; nm -D $PREFIX/lib/libpython3.11.so.1.0 2>/dev/null | grep -E \"_PyPGO_\" || echo \"no _PyPGO_ (good)\"; echo \"[\$(date +\"%F %T\")] V1 DONE\"' > $PGO/pgo_v1_build2.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'make|gcc' | grep -v grep | head -5"
  echo "-- 日志头 --"
  docker exec $CT bash -lc "tail -10 $PGO/pgo_v1_build2.log 2>/dev/null"

  echo
  echo "### 完成：V1 make 已续跑"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
