#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。探测非 /home/qch 位置的残留：其他用户目录、/data、/opt、容器挂载、/tmp、历史 shell。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：非 /home/qch 的残留探测"
  echo

  echo "===== 1. /home 下其他用户 ====="
  ls -la /home 2>/dev/null
  echo "-- /home 顶层二级目录（排除 qch）--"
  find /home -maxdepth 2 -type d ! -path "/home/qch*" 2>/dev/null | head -40

  echo
  echo "===== 2. /data /opt /srv /root ====="
  ls -la /data 2>/dev/null | head -30
  ls -la /opt 2>/dev/null | head -30
  ls -la /srv 2>/dev/null | head -10
  ls -la /root 2>/dev/null | head -30

  echo
  echo "===== 3. 全盘搜 vllmBench / litehost_perf / summary.csv ====="
  echo "-- 目录名 --"
  find / -maxdepth 5 -type d \( -name "litehost_perf" -o -name "*vllmBench*" -o -name "litehost_toolkit" \) 2>/dev/null | grep -v "^/proc\|^/sys" | head -40
  echo "-- 脚本 --"
  find / -maxdepth 6 -name "vllmBench*.sh" 2>/dev/null | grep -v "^/proc\|^/sys\|/home/qch/tools" | head -30
  echo "-- 结果文件 --"
  find / -maxdepth 6 \( -name "summary.csv" -o -name "*.report.txt" \) 2>/dev/null | grep -v "^/proc\|^/sys" | head -30

  echo
  echo "===== 4. 容器挂载与镜像 ====="
  for c in $(docker ps -a --format '{{.Names}}' 2>/dev/null); do
    echo "-- container $c --"
    docker inspect "$c" --format '{{.State.Status}} {{.Config.Image}}' 2>/dev/null
    docker inspect "$c" --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}' 2>/dev/null | head -10
  done
  echo "-- images --"
  docker images --format '{{.Repository}}:{{.Tag}} {{.CreatedSince}}' 2>/dev/null | head -20

  echo
  echo "===== 5. 容器内已装 vllm/torch 及 venv ====="
  docker exec corex5-v0.23.0 bash -lc '
    which python3; python3 -V
    ls /opt 2>/dev/null
    ls -d /opt/*venv* /opt/corex* /opt/python* 2>/dev/null
    python3 -c "import vllm; print(vllm.__version__, vllm.__file__)" 2>&1 | tail -2
    python3 -c "import torch; print(torch.__version__)" 2>&1 | tail -1
    pip list 2>/dev/null | grep -iE "vllm|torch|corex|iluvatar|numpy" | head -20
    env | grep -iE "VLLM|PYTHONPATH|LD_LIBRARY|COREX|ILUVATAR|HUGETEXT" | head -20
    echo "-- /home in container --"; ls /home 2>/dev/null | head -10
    echo "-- /data in container --"; ls /data 2>/dev/null | head -10
  ' 2>&1 | head -60

  echo
  echo "===== 6. 历史命令 / shell 残留 ====="
  ls -la /root/.bash_history /home/*/.bash_history 2>/dev/null | head -10
  for f in /root/.bash_history /home/*/.bash_history; do
    [ -r "$f" ] && { echo "-- $f (tail) --"; tail -30 "$f"; }
  done 2>/dev/null | head -80
  echo "-- /tmp --"
  ls -la /tmp 2>/dev/null | head -30

  echo
  echo "===== 7. 模型与权重 ====="
  ls -la /home/models 2>/dev/null | head -20
  find / -maxdepth 4 -type d -name "Qwen3*" 2>/dev/null | grep -v "^/proc\|^/sys" | head -20

  echo
  echo "### 完成：非 /home/qch 残留探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
