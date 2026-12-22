#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入（只结束自己卡住的提取进程，不删 trace）**。停旧 extract_case.py（整份 json.load 40GB 太慢），改用流式 extract_torch_stream.py 提取 torch 两段×3 case。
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
  echo "### 写入：停旧提取进程 + 流式提取 torch 2段×3case"

  echo
  echo "===== 1. 停掉卡住的旧提取进程（只停自己起的 extract_case.py / docker exec 包装） ====="
  echo "--- before ---"
  pgrep -af 'extract_case' | head -5 || echo "(无)"
  pkill -f 'extract_case.py --torch' 2>/dev/null || true
  # 结束对应的 docker exec 包装（命令行含 extract_case.py 的）
  pkill -f 'for seg in tp2-ixsys-base' 2>/dev/null || true
  sleep 2
  echo "--- after ---"
  pgrep -af 'extract_case' | head -5 || echo "(已清空)"
  free -g | head -2

  echo
  echo "===== 2. 部署流式提取脚本 ====="
  mkdir -p "$A"
  cp -f "$DIR/extract_torch_stream.py" "$A/extract_torch_stream.py"
  echo "extract_torch_stream.py $(wc -l < "$A/extract_torch_stream.py") lines"
  docker exec corex5-py311 bash -lc "ls -la /opt/corex311-cpython-vllm/bin/python3; /opt/corex311-cpython-vllm/bin/python3 -c 'import ijson; print(\"ijson ok\", ijson.__version__)'" 2>&1 | tail -2

  echo
  echo "===== 3. 流式提取 torch 2段×3case（每 case 约 2–6 分钟） ====="
  docker exec corex5-py311 bash -lc 'set -u
PY=/opt/corex311-cpython-vllm/bin/python3
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  echo
  echo "########## $seg ##########"
  for c in bs8_in1_out2048 bs8_in2048_out1 bs8_in1024_out1024; do
    cd_="$R/$seg/$c"
    [ -d "$cd_/trace" ] || { echo "MISS $cd_/trace"; continue; }
    echo "--- $seg/$c torch ---"
    t0=$(date +%s)
    "$PY" "$A/extract_torch_stream.py" --torch "$cd_/trace" 2>&1 | head -c 80000
    echo
    echo "(elapsed $(( $(date +%s) - t0 ))s)"
  done
done' 2>&1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
