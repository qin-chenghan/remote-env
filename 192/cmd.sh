#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 镜像/容器里是否已含 /opt/corex311 (py3.11 venv) —— 省得重新编译。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：查镜像里有没有现成 py3.11 venv"

  echo
  echo "===== 1. 容器内 /opt 全览 ====="
  docker exec corex5-py311 bash -lc 'ls -la /opt/ 2>/dev/null'

  echo
  echo "===== 2. /opt/corex311 是否存在 ====="
  docker exec corex5-py311 bash -lc '
    if [ -d /opt/corex311 ]; then
      echo "存在 /opt/corex311";
      /opt/corex311/bin/python -V 2>&1;
      ls /opt/corex311/bin/ 2>/dev/null | head;
    else
      echo "无 /opt/corex311";
    fi
    echo "-- /opt/python-* --"; ls -ld /opt/python* 2>/dev/null;
    echo "-- 系统 python3.11 --"; which python3.11 2>/dev/null && python3.11 -V 2>&1;
  ' 2>&1 | head -25

  echo
  echo "===== 3. 镜像内 python 版本分布 ====="
  docker exec corex5-py311 bash -lc '
    for p in python3 python3.11 python3.12; do
      w=$(which $p 2>/dev/null); [ -n "$w" ] && echo "$p -> $w : $($p -V 2>&1)"
    done
  ' 2>&1 | head

  echo
  echo "===== 4. 宿主机 /usr/bin/python3.11 ====="
  which python3.11 2>/dev/null && python3.11 -V 2>&1 || echo "宿主机无 python3.11"
  ls -l /usr/bin/python3.11 2>/dev/null
  dnf list installed 'python3.11*' 2>/dev/null | head -5

  echo
  echo "===== 5. set_proxy.sh 是否存在 ====="
  ls -l /home/qch/env/set_proxy.sh 2>/dev/null && echo "有代理脚本"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
