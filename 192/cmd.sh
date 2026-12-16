#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(向 184 传数据)**。192->184 后台 scp 搬 Qwen3-8B / Qwen3-32B 到 184:/home/models/141.61.11.192.bak。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184
DST=/home/models/141.61.11.192.bak
SRC1=/home/models/Qwen3-8B
SRC2=/home/models/Qwen3-32B
LOG=/tmp/mv_models_192to184.log
SSHOPT="-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8"

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：后台 scp 搬 Qwen3-8B/32B -> 184:$DST"

  echo
  echo "===== 1. 免密硬判定（返回码）====="
  if ssh $SSHOPT root@$H184 'command -v scp >/dev/null && echo REMOTE_OK' 2>/dev/null | grep -q REMOTE_OK; then
    echo "免密 OK"
  else
    echo "ERROR: 192->184 免密不通，停止（先配密钥）"; exit 5
  fi

  echo
  echo "===== 2. 源确认 / 目标确认 ====="
  du -sh "$SRC1" "$SRC2" 2>/dev/null
  ssh $SSHOPT root@$H184 "mkdir -p '$DST'; ls -ld '$DST'; df -h /home | tail -1" 2>/dev/null | grep -vE 'Authorized|urllib3|warnings.warn'

  echo
  echo "===== 3. 是否已有残留进程 ====="
  pgrep -af 'scp .*Qwen3' 2>/dev/null || echo "无残留 scp"

  echo
  echo "===== 4. 后台启动搬迁（setsid 脱离，日志 $LOG）====="
  : > "$LOG"
  setsid nohup bash -c "
    set -e
    echo \"[start] \$(date '+%F %T')\" >> $LOG
    scp -r $SSHOPT '$SRC1' root@$H184:'$DST/' >> $LOG 2>&1
    echo \"[8B done] \$(date '+%F %T')\" >> $LOG
    scp -r $SSHOPT '$SRC2' root@$H184:'$DST/' >> $LOG 2>&1
    echo \"[32B done] \$(date '+%F %T')\" >> $LOG
    echo \"[all done] \$(date '+%F %T')\" >> $LOG
  " >/dev/null 2>&1 &
  sleep 3
  echo "-- 后台 pid --"; pgrep -af 'scp .*Qwen3' | head
  echo "-- 日志头 --"; cat "$LOG"

  echo
  echo "===== 5. 进度查询方式（稍后另跑）====="
  echo "192: tail -5 $LOG ; ps aux | grep -c '[s]cp .*Qwen3'"
  echo "184: du -sh $DST/Qwen3-*"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
