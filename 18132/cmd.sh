#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132 安装 NVIDIA aarch64 595.84 驱动：
#   先找用户上传的 .run（/root/transfer、/root、/home/qch/transfer 等），sha256 校验；
#   找不到就在后台续传（curl -C -，log 落盘），本轮结束；找到即执行安装。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DRV_NAME="NVIDIA-Linux-aarch64-595.84.run"
DRV_URL="https://download.nvidia.com/XFree86/Linux-aarch64/595.84/$DRV_NAME"
DRV_SHA256="1a5a0d74315f997155bb814094d364daacea2cebb0d8de4229ab4a91c4ab4319"
DRV="/root/transfer/$DRV_NAME"
INSTALL_LOG="/var/log/nvidia-installer-18132.log"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：找上传的驱动并安装（或后台续传）"
  echo

  echo "===== 0. 清理上次残留 ====="
  pkill -f "NVIDIA-Linux-aarch64-595\.84\.run" 2>/dev/null; true
  sleep 1
  ps -eo pid,etime,args 2>/dev/null | grep -E 'curl.*NVIDIA|nvidia-installer' | grep -v grep | head -5 || true
  echo "previous run driver file: $(ls -la "$DRV" 2>/dev/null || echo none)"
  echo

  echo "===== 1. 找已上传的驱动文件 ====="
  FOUND=""
  for cand in \
      "$DRV" \
      /root/transfer/"$DRV_NAME" \
      /root/"$DRV_NAME" \
      /home/qch/transfer/"$DRV_NAME" \
      /home/qch/"$DRV_NAME" \
      /tmp/"$DRV_NAME" \
      /home/*/"$DRV_NAME" ; do
    if [[ -s "$cand" ]]; then
      echo "candidate: $cand  size=$(stat -c %s "$cand")"
      if echo "$DRV_SHA256  $cand" | sha256sum -c - >/dev/null 2>&1; then
        echo "  => sha256 OK"
        FOUND="$cand"; break
      else
        echo "  => sha256 不匹配（可能未传完）"
      fi
    fi
  done
  # 兜底：全盘找同名 .run
  if [[ -z "$FOUND" ]]; then
    echo "-- find 兜底 --"
    find / -xdev -maxdepth 5 -name "$DRV_NAME" -size +100M 2>/dev/null | while read -r f; do
      echo "found: $f ($(stat -c %s "$f"))"
    done
  fi

  if [[ -z "$FOUND" ]]; then
    echo
    echo "===== 1b. 没有上传文件：后台续传（curl -C -）====="
    # shellcheck disable=SC1091
    source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
    mkdir -p /root/transfer
    nohup curl -L --retry 20 --retry-delay 5 --retry-all-errors --max-time 0 -C - \
      -o "$DRV" "$DRV_URL" > /root/transfer/dl_18132.log 2>&1 &
    echo "started curl pid=$! -> /root/transfer/dl_18132.log"
    sleep 10
    echo "-- 10 秒后大小 --"
    stat -c '%s %y' "$DRV" 2>/dev/null || echo "无文件"
    tail -3 /root/transfer/dl_18132.log 2>/dev/null
    echo
    echo "未找到已上传的驱动；后台却在下载。请把 $DRV_NAME（sha256=$DRV_SHA256）传到"
    echo "/root/transfer/ 后再跑一次本脚本（会自动校验并安装）。"
    echo
    echo "### 完成：等待上传驱动"
    exit 0
  fi

  echo
  echo "===== 2. 使用上传文件: $FOUND ====="
  mkdir -p /root/transfer
  [[ "$FOUND" != "$DRV" ]] && cp -f "$FOUND" "$DRV"
  echo "$DRV_SHA256  $DRV" | sha256sum -c - 2>&1 || { echo "!! sha256 失败，中止"; exit 11; }
  chmod +x "$DRV"
  echo

  echo "===== 3. 禁用并卸载 nouveau ====="
  cat > /etc/modprobe.d/blacklist-nouveau.conf <<'EOF'
blacklist nouveau
options nouveau modeset=0
EOF
  echo "written /etc/modprobe.d/blacklist-nouveau.conf"
  modprobe -r nouveau 2>&1 || true
  echo "nouveau after: $(lsmod 2>/dev/null | grep '^nouveau' || echo none)"
  echo

  echo "===== 4. 安装驱动（--silent）====="
  sh "$DRV" --silent --disable-nouveau --no-nouveau-check --no-cc-version-check --ui=none 2>&1 | tail -30
  echo "installer_rc=$?"
  echo "-- installer 日志尾部 --"
  tail -30 "$INSTALL_LOG" 2>/dev/null || echo "(无 installer 日志)"
  echo

  echo "===== 5. 验证 ====="
  lsmod 2>/dev/null | grep -E '^(nvidia|nouveau)' || echo "(无 nvidia 模块)"
  ls -la /dev/nvidia* 2>&1 | head -10
  echo "-- nvidia-smi --"
  nvidia-smi 2>&1 | head -25
  echo nvidia > /etc/modules-load.d/nvidia.conf 2>/dev/null && echo "written /etc/modules-load.d/nvidia.conf"
  dmesg 2>/dev/null | grep -iE 'nvidia|NVRM' | tail -15 || echo "(无 nvidia dmesg)"
  echo
  echo "NOTE: 若 nvidia-smi 未列出 L20 且模块未加载，执行 reboot 后再跑 nvidia-smi。"
  echo
  echo "### 完成：18132 驱动安装"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
