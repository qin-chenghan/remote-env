#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 184 上 g30061491 的 PGO 工作：目录、产物、脚本、是否可复用。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：184 g30061491 PGO 工作"

  echo
  echo "===== 1. g30061491 目录 ====="
  ls -la /home/g30061491/ 2>/dev/null | head -30

  echo
  echo "===== 2. 找 pgo 相关目录（深度 3）====="
  find /home/g30061491 -maxdepth 3 -type d -iname '*pgo*' 2>/dev/null | head -20
  find /home/g30061491 -maxdepth 3 -type d \( -iname '*cpython*' -o -iname '*cpy311*' -o -iname '*build*' \) 2>/dev/null | head -20

  echo
  echo "===== 3. 找 PGO 构建/采集脚本 ====="
  find /home/g30061491 -maxdepth 4 -type f \( -name '*.sh' -o -name '*.py' \) 2>/dev/null | grep -iE 'pgo|build|profile|gcov|collect' | head -30

  echo
  echo "===== 4. 找 PGO 产物（python3.11 / libpython / venv）====="
  find /home/g30061491 -maxdepth 5 -name 'python3.11' -o -maxdepth 5 -name 'libpython3.11.so*' 2>/dev/null | head -20
  find /home/g30061491 -maxdepth 4 -name 'pyvenv.cfg' 2>/dev/null | head -10

  echo
  echo "===== 5. 找 .gcda / .gcno / profile 数据 ====="
  find /home/g30061491 -maxdepth 5 \( -name '*.gcda' -o -name '*.gcno' \) 2>/dev/null | head -10
  find /home/g30061491 -maxdepth 4 -type d -iname '*profile*' -o -maxdepth 4 -type d -iname '*gcov*' 2>/dev/null | head -10

  echo
  echo "===== 6. 找 PGO 文档/说明 ====="
  find /home/g30061491 -maxdepth 4 -type f \( -iname '*.md' -o -iname 'README*' \) 2>/dev/null | grep -iE 'pgo|lto|build|profile' | head -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
