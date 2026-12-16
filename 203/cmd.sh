#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 x86 corex 镜像 corex5-py311 现状（是否还在、可否 save 传出）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

D="docker -H unix:///var/run/docker.sock"
SV="sudo docker -H unix:///var/run/docker.sock"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：确认 corex5-py311 x86 镜像"

  echo
  echo "===== 1. 默认 docker 是否可用（免 sudo / 需 sudo）====="
  $D info --format 'Root Dir: {{.DockerRootDir}} | Images: {{.Images}} | Containers: {{.Containers}}' 2>&1 | head -3
  echo "-- 若上面失败，试 sudo --"
  $SV info --format 'Root Dir: {{.DockerRootDir}} | Images: {{.Images}} | Containers: {{.Containers}}' 2>&1 | head -3

  echo
  echo "===== 2. 镜像清单（grep corex）====="
  { $D images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}}' 2>/dev/null || $SV images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}}' 2>/dev/null; } | grep -iE 'corex|REPOSITORY' | head -20

  echo
  echo "===== 3. corex5-py311 详细（含 RepoTags / Created / Size）====="
  { $D images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}} | {{.CreatedAt}}' 2>/dev/null || $SV images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}} | {{.CreatedAt}}' 2>/dev/null; } | grep -iE 'py311' | head -20

  echo
  echo "===== 4. inspect 目标镜像 ====="
  for IMG in corex5-py311:source-x86-20261105 corex5-py311; do
    echo "-- $IMG --"
    $D image inspect "$IMG" --format 'ID={{.Id}}
RepoDigests={{.RepoDigests}}
Size={{.Size}} (~{{div .Size 1000000000}}GB)
Created={{.Created}}' 2>&1 | head -8 || \
    $SV image inspect "$IMG" --format 'ID={{.Id}}
Size={{.Size}}
Created={{.Created}}' 2>&1 | head -8
  done

  echo
  echo "===== 5. 其他 docker socket（旧库 corex-old）====="
  ls -l /var/run/docker*.sock 2>/dev/null
  for S in /var/run/docker-old.sock /var/run/docker2.sock; do
    [ -S "$S" ] && { echo "-- $S --"; docker -H "unix://$S" images --format '{{.Repository}}:{{.Tag}} | {{.Size}}' 2>/dev/null | grep -i corex | head; }
  done

  echo
  echo "===== 6. 磁盘余量（决定能否 docker save 落盘）====="
  df -h / /home /data-hdd 2>/dev/null | grep -vE '^tmpfs|^devtmpfs'
  echo "-- /home/docker 占用 --"
  du -sh /home/docker 2>/dev/null

  echo
  echo "===== 7. GPU 设备与驱动 ====="
  ls /dev/iluvatar* 2>/dev/null | head
  which ixsmi >/dev/null 2>&1 && ixsmi 2>&1 | grep -E 'BI-V|MiB' | head -8 || echo "ixsmi 不可用"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
