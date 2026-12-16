#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 lhctl.py 里 "Wrong native build" 校验逻辑 + build.json 结构。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：Wrong native build 校验逻辑"

  echo
  echo "===== 1. lhctl.py 里这条报错 + 相关校验 ====="
  grep -n "Wrong native build" "$D"/*.py 2>/dev/null
  echo "-- 上下文 --"
  grep -rn "Wrong native build" "$D" 2>/dev/null | head
  echo "-- lhctl.py 相关函数 --"
  grep -nE 'native|build\.json|BuildID|build_id|liblitehost|check_native|def check' "$D/lhctl.py" "$D/lh_common.py" "$D/lh_runtime.py" 2>/dev/null | head -30

  echo
  echo "===== 2. 192 当前 liblitehost.build.json ====="
  cat "$D/liblitehost.build.json" 2>/dev/null

  echo
  echo "===== 3. liblitehost.build.log 尾部 ====="
  tail -20 "$D/liblitehost.build.log" 2>/dev/null

  echo
  echo "===== 4. 203 的 build.json（x86 那次的）——从 203 再读====="
  echo "（本脚本在 192，看不到 203，下面省略；203 上 /home/qch/scripts/litehost_perf/liblitehost.build.json = 743 字节）"

  echo
  echo "===== 5. liblitehost.so 的 BuildID ====="
  readelf -n "$D/liblitehost.so" 2>/dev/null | grep -i 'Build ID' | head -2
  echo "-- .so 内是否有版本/构建标识字符串 --"
  strings -a "$D/liblitehost.so" 2>/dev/null | grep -iE 'build|version|sha|LIGHTHOST' | head -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
