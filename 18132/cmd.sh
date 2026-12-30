#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132 安装 NVIDIA L20 aarch64 驱动 595.84（官方 .run）：
#   下载 → 校验 sha256 → 黑名单 nouveau 并卸载 → --silent 安装 → nvidia-smi 验证。
#   不重启机器；如需要重启才能生效，脚本末尾会明确提示。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DRV_URL="https://download.nvidia.com/XFree86/Linux-aarch64/595.84/NVIDIA-Linux-aarch64-595.84.run"
DRV_SHA256="1a5a0d74315f997155bb814094d364daacea2cebb0d8de4229ab4a91c4ab4319"
DRV="/root/transfer/NVIDIA-Linux-aarch64-595.84.run"
INSTALL_LOG="/var/log/nvidia-installer-18132.log"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：安装 NVIDIA aarch64 595.84 驱动（L20）"
  echo

  echo "===== 0. 前置（只读）====="
  uname -r
  echo "kernel-devel: $(ls -d /usr/src/kernels/$(uname -r) 2>/dev/null || echo MISSING)"
  echo "gcc: $(gcc --version 2>/dev/null | head -1)"
  echo "nvidia-smi before: $(command -v nvidia-smi || echo none)"
  lsmod 2>/dev/null | grep -E '^(nouveau|nvidia)' || echo "(无 nouveau/nvidia 模块)"
  lspci 2>/dev/null | grep -iE 'nvidia|3d controller'
  echo

  echo "===== 1. 下载驱动（走 set_proxy）====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  echo "https_proxy=${https_proxy:-<unset>}"
  mkdir -p /root/transfer
  if [[ -s "$DRV" ]] && echo "$DRV_SHA256  $DRV" | sha256sum -c - >/dev/null 2>&1; then
    echo "已有文件且校验通过，跳过下载: $DRV"
  else
    curl -fL --retry 3 --retry-delay 5 --max-time 1800 -C - -o "$DRV" "$DRV_URL" 2>&1 | tail -3
    echo "curl_rc=$?"
  fi
  ls -la "$DRV" 2>&1
  echo "-- sha256 校验 --"
  echo "$DRV_SHA256  $DRV" | sha256sum -c - 2>&1 || { echo "!! sha256 不匹配，中止"; exit 11; }
  echo

  echo "===== 2. 禁用并卸载 nouveau ====="
  cat > /etc/modprobe.d/blacklist-nouveau.conf <<'EOF'
blacklist nouveau
options nouveau modeset=0
EOF
  echo "written /etc/modprobe.d/blacklist-nouveau.conf"
  echo "-- 当前 nouveau 绑定情况 --"
  for d in /sys/bus/pci/devices/*; do
    [[ -f "$d/vendor" ]] && grep -qi 0x10de "$d/vendor" 2>/dev/null && \
      echo "$(basename "$d") driver=$(basename "$(readlink "$d/driver" 2>/dev/null)" 2>/dev/null || echo none)"
  done
  echo "-- modprobe -r nouveau --"
  modprobe -r nouveau 2>&1 || true
  echo "nouveau after: $(lsmod 2>/dev/null | grep '^nouveau' || echo none)"
  echo

  echo "===== 3. 安装驱动（--silent，会现场编译内核模块）====="
  export LOGFILE="$INSTALL_LOG"
  sh "$DRV" --silent --disable-nouveau --no-nouveau-check --no-cc-version-check --ui=none 2>&1 | tail -25
  echo "installer_rc=$?"
  echo "-- installer 日志尾部 --"
  tail -30 "$INSTALL_LOG" 2>/dev/null || echo "(无 installer 日志)"
  echo

  echo "===== 4. 验证 ====="
  lsmod 2>/dev/null | grep -E '^(nvidia|nouveau)' || echo "(无 nvidia 模块?!)"
  ls -la /dev/nvidia* 2>&1 | head -10
  echo "-- nvidia-smi --"
  nvidia-smi 2>&1 | head -25
  echo "-- /etc/modules-load.d --"
  echo nvidia > /etc/modules-load.d/nvidia.conf 2>/dev/null && echo "written /etc/modules-load.d/nvidia.conf" || true
  echo "-- dmesg 尾部 nvidia --"
  dmesg 2>/dev/null | grep -iE 'nvidia|NVRM' | tail -15 || echo "(无 nvidia dmesg)"
  echo
  echo "NOTE: 若上面 nvidia-smi 未列出 L20，且模块未加载，请重启机器一次（reboot）后重新跑 nvidia-smi。"
  echo
  echo "### 完成：18132 驱动安装"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
