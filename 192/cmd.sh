#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 PGO 预检：gcc/gcov 工具版本、磁盘、CPython 源码、gcc multilib 依赖。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname) kernel=$(uname -r)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 PGO 预检"

  echo
  echo "===== 1. 宿主 gcc/gcov 工具 ====="
  gcc --version 2>/dev/null | head -1
  for t in gcc g++ make gcc-ar gcc-ranlib ar ranlib ld as nm readelf gcov-tool gcov-dump; do
    printf '%-12s ' "$t"; command -v $t 2>/dev/null || echo 无
  done
  gcc -dumpfullversion -dumpversion 2>/dev/null
  gcc -dumpmachine 2>/dev/null
  gcc -print-prog-name=lto1 2>/dev/null

  echo
  echo "===== 2. 容器内 gcc/工具（构建在容器里做）====="
  docker exec "$CT" bash -lc '
    gcc --version | head -1; g++ --version | head -1
    for t in make gcc-ar gcc-ranlib ld as nm readelf gcov-tool gcov-dump; do printf "%-12s " $t; command -v $t || echo 无; done
    gcc -dumpfullversion -dumpversion 2>/dev/null; gcc -dumpmachine
    gcc -print-prog-name=lto1
    python3 -V
    echo "libpython headers: $(ls /usr/include/python3.11/Python.h 2>/dev/null || echo 无)"
  ' 2>&1 | head -25

  echo
  echo "===== 3. CPython 3.11.6 源码 tar 是否在 ====="
  find /home/qch /home/qch/env /tmp -maxdepth 3 -name 'Python-3.11*.tar*' 2>/dev/null | head
  ls -l /home/qch/env/corex5-py311-x86_64-20261105/Python-3.11.6.tar.xz 2>/dev/null

  echo
  echo "===== 4. 磁盘 ====="
  df -h / /home /home/qch 2>/dev/null | grep -vE '^tmpfs|^devtmpfs'
  df -h /tmp 2>/dev/null | tail -1

  echo
  echo "===== 5. CPU 核数 / 任务并发参考 ====="
  nproc; lscpu 2>/dev/null | grep -E '^CPU\(s\)|^Model name' | head -3

  echo
  echo "===== 6. 容器内可用编译内存 ====="
  free -g 2>/dev/null | head -2
  docker exec "$CT" bash -lc 'free -g 2>/dev/null | head -2' 2>&1 | head -3

  echo
  echo "===== 7. 现有 venv /opt/corex311 解释器 ====="
  docker exec "$CT" bash -lc 'ls -l /opt/corex311/bin/python3; /opt/corex311/bin/python3 -V; ls /opt/python-3.11.6/bin/python3.11 2>/dev/null && echo "有源码编译的 python3.11"'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
