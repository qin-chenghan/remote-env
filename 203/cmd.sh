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
  echo "### 本轮只读：看 z 的 start_corex.sh、当前容器与镜像，确定他用的环境形态。"

  echo
  echo "== 1. z 的 start_corex.sh 全文 =="
  cat /home/z00992651/start_corex.sh 2>&1

  echo
  echo "== 2. 当前所有容器（运行中 + 已停止，含镜像名）=="
  docker ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}' 2>&1 | head -25

  echo
  echo "== 3. 镜像清单（全量）=="
  docker images --format '{{.Repository}}:{{.Tag}}|{{.ID}}|{{.Size}}|{{.CreatedSince}}' 2>&1 | head -40
  echo "-- 按名字过滤 corex/vllm/iluvatar --"
  docker images 2>&1 | grep -iE 'corex|vllm|iluvatar|py311' | head -10

  echo
  echo "== 4. 运行中容器的详细信息（找 vllm 的）=="
  for c in $(docker ps --format '{{.Names}}' 2>/dev/null); do
    img=$(docker inspect "$c" --format '{{.Config.Image}}' 2>/dev/null)
    echo "-- $c  image=$img"
    docker exec "$c" bash -lc 'ls -d /opt/corex311 /opt/corex311-cpython-vllm 2>/dev/null; for p in /opt/corex311 /opt/corex311-cpython-vllm; do [ -x "$p/bin/python3" ] && echo "   $p -> $($p/bin/python3 -V 2>&1)"; done; echo "   vllm: $($p/bin/python3 -c "import vllm;print(vllm.__version__)" 2>/dev/null)"' 2>/dev/null | head -8
  done

  echo
  echo "== 5. z 今天那轮的 config.txt（记录的实际启动参数）=="
  for d in /home/z00992651/vllmBench/litehost_20261215_11*/; do
    echo "-- $d"
    cat "$d/config.txt" 2>/dev/null | head -12
    echo
  done

  echo
  echo "== 6. z 最新一轮的 server.log 前 30 行（看解释器/容器线索）=="
  L=$(ls -dt /home/z00992651/vllmBench/litehost_20261215_11*/ 2>/dev/null | head -1)
  echo "目录: $L"
  head -30 "$L/logs/server.log" 2>/dev/null | grep -iE 'python|container|corex|prefix|version' | head -10

  echo
  echo "== 7. z 目录下的 litehost_perf（他可能自建了一套）=="
  ls -la /home/z00992651/litehost_perf/ 2>/dev/null | head -20
  echo "-- 他的 bench 脚本 --"
  ls /home/z00992651/litehost_perf/*.sh 2>/dev/null | head -10

  echo
  echo "== 8. 是否有 bash 别名/函数指向 corex 路径 =="
  grep -rn 'corex311\|corex.*image\|corex5' /home/z00992651/*.sh /root/.bashrc /root/.bash_profile 2>/dev/null | head -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
