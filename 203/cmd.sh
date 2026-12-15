#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

D="docker -H unix:///var/run/docker-old.sock"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：确认容器内 vllm 版本 / ixsmi / toolkit / 模型 / 绑核能力。"

  echo
  echo "== 1. vllm 与 python =="
  $D exec corex5-py311 bash -lc '
    echo -n "python: "; /opt/corex311/bin/python3 -V
    echo -n "vllm: "; /opt/corex311/bin/python3 -c "import vllm; print(vllm.__version__)" 2>&1 | tail -1
    echo -n "vllm path: "; /opt/corex311/bin/python3 -c "import vllm,os; print(os.path.dirname(vllm.__file__))" 2>&1 | tail -1
    echo -n "torch: "; /opt/corex311/bin/python3 -c "import torch; print(torch.__version__)" 2>&1 | tail -1
  ' 2>&1 | head -10

  echo
  echo "== 2. ixsmi 是否可用 =="
  $D exec corex5-py311 bash -lc 'which ixsmi; ixsmi --query-gpu=memory.free --format=csv,noheader,nounits 2>&1 | head -4' 2>&1 | head -8
  echo "-- 容器内 corex 驱动库 --"
  $D exec corex5-py311 bash -lc 'ls -d /usr/local/corex /opt/corex-host 2>&1; ls /usr/local/corex/bin/ixsmi 2>&1' 2>&1 | head -5

  echo
  echo "== 3. toolkit 与输出目录可达性 =="
  $D exec corex5-py311 bash -lc '
    echo -n "/home/qch/scripts/litehost_perf: "; [ -d /home/qch/scripts/litehost_perf ] && echo yes || echo no
    echo -n "  lhctl.py: "; [ -f /home/qch/scripts/litehost_perf/lhctl.py ] && echo yes || echo no
    echo -n "  liblitehost.so: "; [ -f /home/qch/scripts/litehost_perf/liblitehost.so ] && echo yes || echo no
    echo -n "  analyze_litehost.py: "; [ -f /home/qch/scripts/litehost_perf/analyze_litehost.py ] && echo yes || echo no
    echo -n "  procutil.py: "; [ -f /home/qch/scripts/litehost_perf/procutil.py ] && echo yes || echo no
    echo -n "  writable: "; touch /home/qch/scripts/litehost_perf/.wtest 2>/dev/null && rm -f /home/qch/scripts/litehost_perf/.wtest && echo yes || echo NO
  ' 2>&1 | head -10

  echo
  echo "== 4. 模型 =="
  $D exec corex5-py311 bash -lc 'ls -d /home/hc/modules/Qwen3-32B-W8A8 2>&1; du -sh /home/hc/modules/Qwen3-32B-W8A8 2>/dev/null' 2>&1 | head -3

  echo
  echo "== 5. GPU 与 taskset 可用性 =="
  $D exec corex5-py311 bash -lc 'ls /dev/iluvatar* 2>/dev/null | tr "\n" " "; echo; which taskset; nproc' 2>&1 | head -6
  echo "-- 宿主侧 GPU 现状 --"
  /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E 'MiB /' | head -4

  echo
  echo "== 6. 容器内现有 bench 脚本 =="
  $D exec corex5-py311 bash -lc 'ls -la /home/qch/scripts/litehost_perf/*.sh 2>/dev/null | head -10' 2>&1 | head -12

  echo
  echo "== 7. 容器内 view 的磁盘（输出目录所在）=="
  $D exec corex5-py311 bash -lc 'df -h /home/qch | tail -1' 2>&1 | head -3
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
