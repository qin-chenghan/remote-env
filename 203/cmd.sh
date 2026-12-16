#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。修上一版：临时 dockerd 用空 --config-file 绕开 daemon.json 的 data-root 冲突，
# 按镜像 ID 从 /home/docker 旧库 docker save 到 /data-hdd。不碰主 daemon。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

OLDROOT=/home/docker
SOCK=/var/run/docker-old2.sock
EXEC=/tmp/docker-old2-exec
PIDF=/var/run/docker-old2.pid
EMPCFG=/tmp/dockerd-old2-empty.json
DLOGF=/tmp/dockerd-old2.log
OUTTAR=/data-hdd/corex5-py311-x86.tar
IMGID=438486a0cac34c0f6802d9af065b2e9ca67b7ef1ec9504f0b2432d108e1c9fb1

cleanup_daemon() {
  sudo kill "$(sudo cat "$PIDF" 2>/dev/null)" 2>/dev/null || true
  sleep 2
  sudo pkill -f "docker-old2.sock" 2>/dev/null || true
}

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：临时 dockerd(空cfg) 读 /home/docker → save 镜像 $IMGID → /data-hdd"

  echo
  echo "===== A. 现状 ====="
  sudo docker info --format '主 RootDir: {{.DockerRootDir}} | Images: {{.Images}}' 2>&1 | head -1
  echo "-- 是否已有别的临时 dockerd 占用 ----"
  pgrep -af 'dockerd .*docker-old' 2>/dev/null || echo "无临时 dockerd"
  echo "-- 主 daemon.json --"
  sudo cat /etc/docker/daemon.json 2>/dev/null
  echo "-- 旧库镜像元数据数 / 目标镜像是否存在 --"
  sudo ls "$OLDROOT/image/overlay2/imagedb/content/sha256/$IMGID" 2>/dev/null && echo "目标镜像元数据存在" || echo "未见该 ID 元数据"
  echo "-- 磁盘 --"
  df -h /data-hdd "$OLDROOT" | grep -vE '^tmpfs'

  echo
  echo "===== B. 起临时 dockerd（空 config-file，绕开 data-root 冲突）====="
  cleanup_daemon
  sudo rm -rf "$EXEC" "$SOCK" "$PIDF" 2>/dev/null || true
  echo '{}' | sudo tee "$EMPCFG" >/dev/null
  sudo nohup dockerd \
      --config-file "$EMPCFG" \
      --data-root "$OLDROOT" \
      --exec-root "$EXEC" \
      --pidfile "$PIDF" \
      -H "unix://$SOCK" \
      --iptables=false --ip6tables=false --bridge=none \
      > "$DLOGF" 2>&1 &
  echo "等待就绪..."
  ok=0
  for i in $(seq 1 40); do
    if sudo docker -H "unix://$SOCK" info >/dev/null 2>&1; then echo "就绪 (${i}s)"; ok=1; break; fi
    sleep 1
  done
  if [ "$ok" != 1 ]; then
    echo "ERROR: 临时 dockerd 未就绪，日志尾部："
    sudo tail -25 "$DLOGF"
  else
    sudo docker -H "unix://$SOCK" info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}}' 2>&1 | head -2
    echo "-- 旧库镜像清单（前 20）--"
    sudo docker -H "unix://$SOCK" images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}}' 2>&1 | head -20

    echo
    echo "===== C. docker save 镜像 $IMGID → $OUTTAR ====="
    if sudo docker -H "unix://$SOCK" image inspect "$IMGID" >/dev/null 2>&1; then
      sudo docker -H "unix://$SOCK" image inspect "$IMGID" --format 'Id={{.Id}}
Size={{.Size}}
Created={{.Created}}' 2>&1 | head -4
      echo "-- 开始 save（约 24G，耐心等）... $(date '+%T') --"
      sudo docker -H "unix://$SOCK" save -o "$OUTTAR" "$IMGID" && echo "save OK $(date '+%T')" || echo "save FAILED rc=$?"
      ls -lh "$OUTTAR" 2>&1
      echo "-- tar manifest 校验 --"
      tar -tf "$OUTTAR" 2>/dev/null | grep -E 'manifest.json|repositories|/json$' | head -5
      echo "-- tar 内镜像名 --"
      tar -xOf "$OUTTAR" manifest.json 2>/dev/null | head -c 400; echo
    else
      echo "ERROR: 按 ID 找不到镜像，尝试按 tag。"
      sudo docker -H "unix://$SOCK" images --format '{{.Repository}}:{{.Tag}} {{.ID}}' 2>&1 | grep -i corex
    fi
  fi

  echo
  echo "===== D. 关闭临时 dockerd，复核主 daemon ====="
  cleanup_daemon
  sudo docker info --format '主 RootDir: {{.DockerRootDir}} | Images: {{.Images}}' 2>&1 | head -1
  ls -lh "$OUTTAR" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
