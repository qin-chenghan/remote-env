#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。容器内跑 install_in_container.sh：编 CPython3.11 + venv + 装 14 wheel + requirements。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
B_HOST=/home/qch/env/corex5-py311-x86_64-20261105
B_CT=/home/qch/env/corex5-py311-x86_64-20261105
L=/home/qch/env/install_corex311.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：容器内建 py3.11 venv（install_in_container.sh）"

  echo
  echo "===== 1. 容器内准备 ====="
  docker exec "$CT" bash -lc "id -u; uname -m; ls -ld /mnt 2>&1; ls -d $B_CT 2>&1 | head -1"

  echo
  echo "===== 2. 软链 /mnt/corex311-bundle -> bundle ====="
  docker exec "$CT" bash -lc "ln -sfn '$B_CT' /mnt/corex311-bundle && ls -ld /mnt/corex311-bundle"

  echo
  echo "===== 3. 改 pip index 用 pypi（aliyun 经代理不通）====="
  docker exec "$CT" bash -lc '
    env | grep -iE "PIP_INDEX|http_proxy" | head
  '

  echo
  echo "===== 4. 后台跑 install_in_container.sh（带代理 + pypi 源）====="
  : > "$L"
  docker exec -d "$CT" bash -lc "
    export PIP_INDEX_URL=https://pypi.org/simple
    export PIP_TRUSTED_HOST=pypi.org
    source /home/qch/env/set_proxy.sh
    echo '[start] '\$(date '+%F %T')' step1: install_in_container' >> $L
    bash /mnt/corex311-bundle/install_in_container.sh >> $L 2>&1
    echo '[done] rc='\$?' '\$(date '+%F %T') >> $L
  "
  sleep 5
  echo "-- 容器内进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'install_in_container|configure|make|pip' | head"
  echo "-- 日志头 --"
  docker exec "$CT" bash -lc "cat $L 2>/dev/null | head -20"

  echo
  echo "===== 5. 查询方式 ====="
  echo "进度: docker exec $CT bash -lc 'tail -f $L'  （宿主也挂 /home，日志在容器 /tmp 不持久，下次脚本会再打 tail）"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
