#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。从 /home/docker 旧库用临时 dockerd 取出 corex5-py311 x86 镜像，save 到 /data-hdd。
# 不修改主 daemon 配置/不 restart 主 docker；临时 daemon 独立 socket+exec-root，用完即 kill。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

OLDROOT=/home/docker
SOCK=/var/run/docker-old.sock
EXEC=/var/run/docker-old-exec
PIDF=/var/run/docker-old.pid
DLOGF=/tmp/dockerd-old.log
OUTTAR=/data-hdd/corex5-py311-x86.tar

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：临时 dockerd 读 /home/docker 旧库 → docker save → /data-hdd"

  echo
  echo "===== A. 只读前置 ====="
  echo "-- 主 daemon 现状 --"
  sudo docker info --format '主 RootDir: {{.DockerRootDir}}' 2>&1 | head -1
  echo "-- 老库结构 --"
  sudo ls -1 "$OLDROOT" 2>&1 | head
  echo "-- 老库 overlay2 层数 --"
  sudo ls "$OLDROOT/image/overlay2" 2>/dev/null | wc -l
  echo "-- 老库 repositories.json --"
  sudo cat "$OLDROOT/image/overlay2/repositories.json" 2>/dev/null | head -c 600; echo
  echo "-- 老库 image 元数据目录 --"
  sudo ls "$OLDROOT/image/overlay2/imagedb/content/sha256" 2>/dev/null | wc -l
  echo "-- 老库容器数 + restart policy 统计（防止临时 daemon 拉起容器）--"
  sudo sh -c "ls -1 $OLDROOT/containers 2>/dev/null | wc -l"
  sudo sh -c "grep -h '\"Name\"' $OLDROOT/containers/*/config.v2.json 2>/dev/null | head -20"
  sudo sh -c "grep -ho '\"RestartPolicy\":{[^}]*}' $OLDROOT/containers/*/config.v2.json 2>/dev/null | sort | uniq -c | head"
  echo "-- dockerd 版本 --"
  sudo dockerd --version 2>&1 | head -1
  echo "-- 磁盘 --"
  df -h /data-hdd "$OLDROOT" / | grep -vE '^tmpfs'
  echo "-- 临时 socket 是否已存在 --"
  ls -l "$SOCK" "$PIDF" 2>/dev/null || echo "无残留"

  echo
  echo "===== B. 起临时 dockerd 指向 $OLDROOT ====="
  sudo pkill -f "docker-old.sock" 2>/dev/null || true
  sleep 1
  sudo rm -rf "$EXEC" "$SOCK" "$PIDF" 2>/dev/null || true
  sudo nohup dockerd \
      --data-root "$OLDROOT" \
      --exec-root "$EXEC" \
      --pidfile "$PIDF" \
      -H "unix://$SOCK" \
      --iptables=false --ip6tables=false --bridge=none \
      --storage-driver overlay2 \
      > "$DLOGF" 2>&1 &
  echo "临时 dockerd 拉起，等待就绪..."
  for i in $(seq 1 30); do
    if sudo docker -H "unix://$SOCK" info >/dev/null 2>&1; then echo "就绪 (${i}s)"; break; fi
    sleep 1
  done
  echo "-- 临时 daemon info --"
  sudo docker -H "unix://$SOCK" info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Storage: {{.Driver}}' 2>&1 | head -2
  if ! sudo docker -H "unix://$SOCK" info >/dev/null 2>&1; then
    echo "ERROR: 临时 dockerd 未就绪，日志尾部："
    sudo tail -30 "$DLOGF"
  fi
  echo "-- 老库镜像清单（grep corex）--"
  sudo docker -H "unix://$SOCK" images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}}' 2>&1 | grep -iE 'corex|REPOSITORY' | head -20

  IMG=$(sudo docker -H "unix://$SOCK" images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -i 'corex5-py311' | head -1)
  echo "-- 选定镜像: [$IMG] --"

  echo
  echo "===== C. docker save → $OUTTAR ====="
  if [ -z "$IMG" ]; then
    echo "ERROR: 没找到 corex5-py311，跳过 save。保留临时 daemon 供排查。"
  else
    echo "-- inspect $IMG --"
    sudo docker -H "unix://$SOCK" image inspect "$IMG" --format 'Id={{.Id}} Size={{.Size}} Created={{.Created}}' 2>&1 | head -5
    echo "-- 开始 save（24G 级，耐心等待）... $(date '+%T') --"
    sudo docker -H "unix://$SOCK" save -o "$OUTTAR" "$IMG" && echo "save OK $(date '+%T')" || echo "save FAILED rc=$?"
    ls -lh "$OUTTAR" 2>&1
    echo "-- 校验 tar 可读（列 manifest）--"
    tar -tf "$OUTTAR" 2>/dev/null | grep -E 'manifest.json|repositories|^[0-9a-f]{64}/json' | head -5
  fi

  echo
  echo "===== D. 关闭临时 dockerd（恢复主 daemon 不受影响）====="
  sudo kill "$(sudo cat "$PIDF" 2>/dev/null)" 2>/dev/null || true
  sleep 2
  sudo pkill -f "docker-old.sock" 2>/dev/null || true
  echo "已关闭临时 dockerd"
  echo "-- 主 daemon 复核（应仍是 /data-ssd/docker）--"
  sudo docker info --format '主 RootDir: {{.DockerRootDir}} | Images: {{.Images}}' 2>&1 | head -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
