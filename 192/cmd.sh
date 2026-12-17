#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 V1 Makefile 里 all/build_all 目标现状，诊断 "No rule to make target build_all"。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：V1 Makefile 目标诊断"

  echo
  echo "===== 1. V1 Makefile 里的 all / build_all / profile-opt 目标 ====="
  docker exec "$CT" bash -lc '
    grep -nE "^(all|build_all|profile-opt|profile-opt-clean)[ \t]*:" /pgo/v1/obj/Makefile | head -10
    echo "-- CFLAGS_NODIST 行 --"; grep -nE "^CFLAGS_NODIST|^LDFLAGS_NODIST" /pgo/v1/obj/Makefile | head -4
    echo "-- PVERSION/LIBRARY_OBJS 附近 --"; grep -n "build_all" /pgo/v1/obj/Makefile | head -10
  ' 2>&1 | head -25

  echo
  echo "===== 2. 对比 G1 Makefile 的 all 目标（它成功了）====="
  docker exec "$CT" bash -lc 'grep -nE "^(all|build_all|profile-opt)[ \t]*:" /pgo/g1/obj/Makefile | head -10'

  echo
  echo "===== 3. 原始源 Makefile 里 all 目标 ====="
  docker exec "$CT" bash -lc 'grep -nE "^(all|build_all|profile-opt)[ \t]*:" /pgo/Python-3.11.6/Makefile.pre.in 2>/dev/null | head -10; grep -n "build_all" /pgo/Python-3.11.6/Makefile.pre.in 2>/dev/null | head -5'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
