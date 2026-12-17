#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。读 184 g30061491 PGO 的关键脚本（stage8a/8c 构建、profile 控制、构建支持）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

A=/home/g30061491/cpy311_vllm_pgo_s8a_v1_g1_lto
C=/home/g30061491/cpy311_vllm_pgo_s8c_v1_v1_lto_build
R=/home/g30061491/cpy311_vllm_pgo

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：g30061491 PGO 关键脚本内容"

  echo
  echo "===== 0. 目录清单 ====="
  ls -la "$A" 2>/dev/null
  echo "-- s8c --"; ls -la "$C" 2>/dev/null
  echo "-- 主目录 --"; ls -la "$R" 2>/dev/null | head -30

  echo
  echo "===== 1. stage8a.py（插桩+PGO 构建）关键 ====="
  wc -l "$A/stage8a.py" 2>/dev/null
  grep -nE 'gcc|CFLAGS|LDFLAGS|configure|profile|gcov_bridge|gcov-tool|make |LTO|LTO_FLAGS|LIBRARY_OBJS|build_all|altinstall|build_support|profile_control' "$A/stage8a.py" 2>/dev/null | head -40

  echo
  echo "===== 2. build_support.py 关键（CFLAGS/桥接/编译命令）====="
  wc -l "$A/build_support.py" 2>/dev/null
  grep -nE 'gcc|CFLAGS|LDFLAGS|fprofile|fno-|flto|gcov_bridge|LIBRARY_OBJS|configure|make ' "$A/build_support.py" 2>/dev/null | head -40

  echo
  echo "===== 3. profile_control.py（reset/dump 桥接接口）====="
  wc -l "$A/profile_control.py" 2>/dev/null
  head -80 "$A/profile_control.py" 2>/dev/null

  echo
  echo "===== 4. s8c stage8c.py / build_v1.py（反馈编译）关键 ====="
  grep -nE 'fprofile-use|fprofile-correction|fopt-info|flto|configure|gcda|gcov-tool|merge|gcno|CFLAGS|LDFLAGS|install' "$C/stage8c.py" "$C/build_v1.py" "$C/build_support.py" 2>/dev/null | head -40

  echo
  echo "===== 5. step8a.sh / step8c.sh ====="
  cat "$A/step8a.sh" 2>/dev/null | head -60
  echo '--- step8c ---'
  cat "$C/step8c.sh" 2>/dev/null | head -60

  echo
  echo "===== 6. 找 gcov_bridge.c 源 ====="
  find "$R" -maxdepth 4 -name 'gcov_bridge*' 2>/dev/null | head
  find /home/g30061491 -maxdepth 3 -name 'gcov_bridge.c' 2>/dev/null | head

  echo
  echo "===== 7. 主目录 README/SOURCES ====="
  ls "$R"/*.md 2>/dev/null
  head -60 "$A/README.md" 2>/dev/null
  echo '-- s8c README --'
  head -40 "$C/README.md" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
