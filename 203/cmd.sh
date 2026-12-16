#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 203 是否有 py3.11（venv/系统），以及它是怎么来的、路径、装了啥。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 py3.11 溯源"

  echo
  echo "===== 1. 找 3.11 解释器 ====="
  which -a python3.11 python3 python 2>/dev/null
  ls -l /usr/bin/python3* /usr/local/bin/python3* 2>/dev/null | head

  echo
  echo "===== 2. 找 /opt 下 python/venv ====="
  ls -ld /opt/python* /opt/corex311* /opt/venv* /opt/*3.11* 2>/dev/null
  echo "-- /opt 一级 --"; ls -1 /opt/ 2>/dev/null | head -30

  echo
  echo "===== 3. 容器内 py3.11 现状（corex5-py311 里）====="
  if docker ps --format '{{.Names}}' | grep -qx corex5-py311; then
    docker exec corex5-py311 bash -lc '
      echo "which python3.11: $(which python3.11 2>/dev/null)";
      echo "which python3: $(which python3 2>/dev/null) / $(python3 -V 2>&1)";
      echo "-- /opt --"; ls -1 /opt 2>/dev/null | head;
      echo "-- venv? --"; ls -ld /opt/corex311 /opt/venv* 2>/dev/null;
      echo "-- corex311 py --"; /opt/corex311/bin/python3 -V 2>&1 | head -2
    ' 2>&1 | head -25
  else
    echo "容器未运行，跳过"
  fi

  echo
  echo "===== 4. 历史线索：venv 创建痕迹 ====="
  echo "-- 找 pyvenv.cfg（任意 3.11 venv）--"
  find /home /opt -maxdepth 4 -name 'pyvenv.cfg' 2>/dev/null | head -10 | while read f; do echo "== $f =="; cat "$f" 2>/dev/null | grep -iE 'version|home|executable' | head -3; done

  echo
  echo "===== 5. 系统是否装过 3.11（dnf/rpm）====="
  rpm -qa 2>/dev/null | grep -iE 'python3\.11|python311' | head
  ls /usr/local/lib/python3.11 2>/dev/null | head -3
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
