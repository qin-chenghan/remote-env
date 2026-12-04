#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。回传 145 宿主 /home/qch/docs/opt 的文档清单与内容（每文件截断 600 行），
#       并核对 vllm 容器内 shm_broadcast 热补丁、.orig 备份与微基准脚本是否仍在。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  set -x

  echo "== 0. docs/opt 清单 =="
  ls -la /home/qch/docs/opt 2>&1
  du -sh /home/qch/docs/opt 2>&1
  for f in /home/qch/docs/opt/*; do
    [ -f "$f" ] || continue
    printf '%s  ' "$f"; wc -lc < "$f"
  done

  echo "== 1. docs/opt 内容（每个文本文件最多 600 行） =="
  for f in /home/qch/docs/opt/*; do
    [ -f "$f" ] || continue
    case "$f" in
      *.md|*.txt|*.log|*.json|*.py|*.sh) ;;
      *) echo "SKIP non-text: $f"; continue ;;
    esac
    echo "===== FILE: $f ====="
    n=$(wc -l < "$f" 2>/dev/null || echo 0)
    if [ "${n:-0}" -gt 600 ]; then
      sed -n '1,600p' "$f"
      echo "...[truncated: total $n lines]"
    else
      cat "$f"
    fi
    echo "===== EOF: $f ====="
  done

  echo "== 2. 容器与补丁现状 =="
  docker ps --format '{{.Names}}	{{.Image}}	{{.Status}}' 2>&1 | head -30
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx vllm; then
    docker exec vllm bash -lc '
      echo "--- shm_broadcast / utils 文件 ---"
      ls -l /usr/local/lib/python3.12/site-packages/vllm/distributed/device_communicators/shm_broadcast.py* 2>&1
      ls -l /usr/local/lib/python3.12/site-packages/vllm/distributed/utils.py* 2>&1
      echo "--- hotspot-opt 标注 ---"
      grep -n "hotspot-opt" /usr/local/lib/python3.12/site-packages/vllm/distributed/device_communicators/shm_broadcast.py 2>&1 | head -20
      grep -n "hotspot-opt" /usr/local/lib/python3.12/site-packages/vllm/distributed/utils.py 2>&1 | head -10
      echo "--- 补丁/微基准脚本 ---"
      ls -l /tmp/apply_hotspot_opt.py /tmp/spin_bench.py 2>&1
    ' 2>&1 | head -80
  else
    echo "NO local container named vllm on 145; containers above."
  fi

  echo "== 3. 198 连通性（只读，仅诊断） =="
  ping -c 2 -W 2 90.91.147.198 2>&1 | tail -3
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@90.91.147.198 true 2>&1 | head -3
  echo "ssh_probe_rc=${PIPESTATUS[0]}"

  set +x
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
