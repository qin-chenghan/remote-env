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
  echo "### 本轮只读：确认第二个 dockerd 是否活着、容器状态、能否直接用。"

  echo
  echo "== 1. 两个 dockerd 进程现状 =="
  pgrep -af 'dockerd' 2>/dev/null | head -5
  echo "-- socket 文件 --"
  ls -l /var/run/docker.sock /var/run/docker-old.sock 2>&1

  echo
  echo "== 2. 第二个 daemon 是否可用 =="
  docker -H unix:///var/run/docker-old.sock info 2>&1 | grep -E 'Server Version|Docker Root Dir|Containers|Running|Images' | head -8

  echo
  echo "== 3. 第二个 daemon 上的容器 =="
  docker -H unix:///var/run/docker-old.sock ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}' 2>&1 | head -15

  echo
  echo "== 4. 第二个 daemon 上的镜像 =="
  docker -H unix:///var/run/docker-old.sock images 2>&1 | head -15

  echo
  echo "== 5. corex5-py311 容器详情 =="
  docker -H unix:///var/run/docker-old.sock inspect corex5-py311 --format '{{.State.Status}} | {{.Config.Image}} | {{range .Mounts}}{{.Source}}->{{.Destination}} {{end}}' 2>&1 | head -5

  echo
  echo "== 6. 容器内 /opt/corex311 是否在（只读 exec）=="
  docker -H unix:///var/run/docker-old.sock exec corex5-py311 bash -lc '
    for p in /opt/corex311 /opt/corex311-cpython-vllm; do
      [ -x "$p/bin/python3" ] && echo "  $p -> $($p/bin/python3 -V 2>&1)"
    done
    echo "  vllm: $($p/bin/python3 -c \"import vllm;print(vllm.__version__)\" 2>/dev/null)"
    echo "  /home/qch 可见: $([ -d /home/qch/scripts/litehost_perf ] && echo yes || echo no)"
    echo "  /home/z00992651 可见: $([ -d /home/z00992651 ] && echo yes || echo no)"
    echo "  /home/hc 模型可见: $([ -d /home/hc/modules/Qwen3-32B-W8A8 ] && echo yes || echo no)"
    echo "  GPU: $(ls /dev/iluvatar* 2>/dev/null | tr \"\n\" \" \")"
  ' 2>&1 | head -12

  echo
  echo "== 7. 该 daemon 的 docker CLI 便捷方式（是否有别名/环境变量）=="
  grep -rn 'docker-old' /root/.bashrc /root/.bash_profile /home/z00992651/.bashrc 2>/dev/null | head -5
  echo "-- DOCKER_HOST 是否已设 --"
  echo "DOCKER_HOST=${DOCKER_HOST:-<未设置>}"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
