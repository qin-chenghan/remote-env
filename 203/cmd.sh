#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：定位 203 的 vLLM 安装位置（无 corex 容器、宿主无 /opt/corex311）。"

  echo
  echo "== 1. 找 vllm 安装 =="
  find /opt /usr/local /home/hc /home/qch -maxdepth 5 -name 'vllm' -type d 2>/dev/null | head -10
  echo "-- 找 site-packages 下的 vllm 目录 --"
  find / -xdev -maxdepth 8 -type d -name 'vllm' -path '*site-packages*' 2>/dev/null | head -8

  echo
  echo "== 2. 找 python 环境（含 vllm 的）=="
  for p in /usr/bin/python3 /usr/local/bin/python3 /opt/*/bin/python3 /home/hc/*/bin/python3; do
    [ -x "$p" ] || continue
    v=$("$p" -c 'import vllm;print(vllm.__version__)' 2>/dev/null)
    [ -n "$v" ] && echo "  $p -> vllm $v"
  done

  echo
  echo "== 3. 上一轮 base 数据里的解释器线索 =="
  L=/home/qch/scripts/litehost_perf/vllmBench/e2e-analysis-base1
  ls "$L" 2>/dev/null | head -8
  echo "-- server.log 前几行（看启动用的解释器）--"
  head -5 "$L/logs/server.log" 2>/dev/null
  echo "-- server.process.json --"
  cat "$L/server.process.json" 2>/dev/null | head -5
  echo "-- control 目录 --"
  ls "$L/control" 2>/dev/null | head; cat "$L/control/"*.json 2>/dev/null | head -10

  echo
  echo "== 4. 现役 base 脚本头 20 行（含 PREFIX/PYTHON_BIN）=="
  sed -n '1,45p' /home/qch/scripts/litehost_perf/vllmBench_lite_base.sh

  echo
  echo "== 5. 系统 python 是否有 vllm =="
  /usr/bin/python3 -c 'import vllm;print("vllm", vllm.__version__, vllm.__file__)' 2>&1 | head -3

  echo
  echo "== 6. 环境模块 / conda =="
  ls /opt 2>/dev/null | head -15
  ls -d /home/hc/*venv* /home/hc/*conda* /home/hc/miniconda* 2>/dev/null | head -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
