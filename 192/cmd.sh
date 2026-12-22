#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入（只产提取 JSON，不删 trace）**。在容器 corex5-py311 内对 192 TP2 timeline 4 段×3 case 跑 extract_case.py，12 份 JSON 打印到日志供 pull 归档。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
R=$D/vllmBench-tp2-final
A=$D/analysis
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：容器内提取 192 TP2 timeline 4段×3case 指标 JSON"

  echo
  echo "===== 1. 现状 ====="
  tail -4 "$D/tp2_timeline_chain.log" 2>/dev/null | cut -c1-120
  docker exec corex5-py311 bash -lc "pgrep -af 'chain_tp2_timeline|vllmBench_lite_final|api_server|ixsys' | grep -v pgrep | head -3" || echo "无进程"
  df -h /home | tail -1
  ls "$R"

  echo
  echo "===== 2. 部署 extract_case.py（宿主与容器共享 /home） ====="
  mkdir -p "$A"
  cp -f "$DIR/extract_case.py" "$A/extract_case.py"
  echo "extract_case.py $(wc -l < "$A/extract_case.py") lines"

  echo
  echo "===== 3. 容器内提取 12 份 JSON ====="
  docker exec corex5-py311 bash -lc 'set -u
PY=/opt/corex311-cpython-vllm/bin/python3
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
for seg in tp2-ixsys-base_20261221_193509 tp2-ixsys-opt_20261221_201535 tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  echo
  echo "########## $seg ##########"
  for c in bs8_in1_out2048 bs8_in2048_out1 bs8_in1024_out1024; do
    cd_="$R/$seg/$c"
    [ -d "$cd_" ] || { echo "MISS $cd_"; continue; }
    if [ -f "$cd_/$c.ixsys.ptrace" ]; then
      echo "--- $seg/$c ixsys ---"
      "$PY" "$A/extract_case.py" --ixsys "$cd_/$c.ixsys.ptrace" 2>&1 | head -c 60000
      echo
    elif [ -d "$cd_/trace" ]; then
      echo "--- $seg/$c torch ---"
      "$PY" "$A/extract_case.py" --torch "$cd_/trace" 2>&1 | head -c 60000
      echo
    else
      echo "MISS trace/ixsys in $cd_"; ls "$cd_"
    fi
  done
done' 2>&1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
