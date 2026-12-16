#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认容器内能否用 py3.11 建 venv：容器 OS / /usr/bin/python3.11 / gcc 等。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：容器内建 3.11 venv 可行性"

  echo
  echo "===== 1. 容器 OS / 解释器 ====="
  docker exec corex5-py311 bash -lc '
    grep -E "^PRETTY_NAME|^VERSION=" /etc/os-release 2>/dev/null | head -2
    echo "-- /usr/bin/python* --"; ls -l /usr/bin/python3* 2>/dev/null | head
    echo "-- 宿主 python3.11 在容器可见? --"; ls -l /usr/bin/python3.11 2>/dev/null || echo "容器内无 /usr/bin/python3.11"
    echo "-- /usr/local/bin/python* --"; ls -l /usr/local/bin/python3* 2>/dev/null | head
  ' 2>&1 | head -20

  echo
  echo "===== 2. 容器内 py3.12 venv 模块可用?（测试建 venv 能力）====="
  docker exec corex5-py311 bash -lc '
    python3 -m venv --help >/dev/null 2>&1 && echo "py3.12 venv 可用" || echo "py3.12 venv 不可用"
    python3 -c "import ensurepip; print(\"py3.12 ensurepip OK\")" 2>&1 | head -2
  ' 2>&1 | head

  echo
  echo "===== 3. 关键：是否想把 venv 建在 /opt/corex311（容器内）还是 /home（持久挂载）====="
  echo "容器 -v /home:/home 持久；/opt 在容器层，容器重建会丢"
  docker exec corex5-py311 bash -lc 'ls -ld /opt /home/qch/env 2>&1'

  echo
  echo "===== 4. 宿主 3.11 能否映射进容器（思路：-v /usr/bin/python3.11 或 -v 宿主lib）====="
  echo "宿主: $(/usr/bin/python3.11 -V 2>&1)"
  ldd /usr/bin/python3.11 2>&1 | head -8

  echo
  echo "===== 5. 宿主 openEuler 3.11 的 venv 建出来能不能跑（宿主侧试建到 /tmp）====="
  rm -rf /tmp/t311venv
  /usr/bin/python3.11 -m venv /tmp/t311venv 2>&1 | head -3
  /tmp/t311venv/bin/python -V 2>&1
  rm -rf /tmp/t311venv
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
