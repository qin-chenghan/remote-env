#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。搜宿主 /mnt 等与容器 cpu_moe 内部文件系统里的模型 config.json。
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
  echo "### script: 132 只读搜模型目录（宿主 /mnt /root /opt 与容器内）"
  echo

  echo "== 1. 宿主其他挂载点找 config.json =="
  timeout 20 find /mnt /root /opt /srv /workspace 2>/dev/null -maxdepth 4 -type f -name config.json | head -30 || true
  echo "-- 宿主 /mnt 目录 --"
  ls -la /mnt 2>/dev/null | head -20 || true

  echo
  echo "== 2. 容器 cpu_moe 内找 config.json（排除 /data /home /mnt 等宿主 bind） =="
  timeout 30 docker exec cpu_moe bash -lc '
    for d in / /model /models /opt /srv /workspace /root /usr/local; do
      [ -d "$d" ] || continue
      find "$d" -maxdepth 4 -type f -name config.json 2>/dev/null
    done | sort -u | head -40
  ' 2>&1 | head -40 || true

  echo
  echo "== 3. 容器 cpu_moe 顶层目录与 /model* =="
  timeout 10 docker exec cpu_moe bash -lc 'ls -la / ; echo "--"; ls -la /model /models 2>/dev/null' 2>&1 | head -50 || true

  echo
  echo "== 4. 其它容器的 mounts 里有没有模型路径 =="
  timeout 10 docker ps -a --format '{{.Names}}' 2>/dev/null | head -30 | while read -r c; do
    m=$(timeout 3 docker inspect "$c" --format '{{range .Mounts}}{{.Source}}:{{.Destination}} {{end}}' 2>/dev/null | tr ' ' '\n' | grep -Ei 'model|weight|codex|DeepSeek|dsv' | head -5)
    [[ -n "$m" ]] && { echo "-- $c --"; echo "$m"; }
  done

  echo
  echo "== 5. 宿主按名字找 model/weight/codex 相关目录 =="
  timeout 15 find /data /home /mnt -maxdepth 3 -type d \( -iname "*codex*" -o -iname "*model*" -o -iname "*weight*" \) 2>/dev/null | head -30 || true

  echo
  echo "### 完成：模型目录搜索"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
