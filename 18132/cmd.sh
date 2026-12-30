#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。18132 第三轮：用 /home/qch/env/set_proxy.sh 起代理后，
#   测试能否直接下载 NVIDIA aarch64 驱动（595.84）与 aliyun/dnf 镜像；确认最终选型。
#   不装任何东西。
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
  echo "### 只读：代理 + 驱动下载可达性"
  echo

  echo "===== 1. 代理脚本 ====="
  ls -la /home/qch/env/set_proxy.sh 2>&1 | head -2
  if [[ -f /home/qch/env/set_proxy.sh ]]; then
    echo "-- 内容（只看 export/赋值行）--"
    grep -vE '^\s*(#|$)' /home/qch/env/set_proxy.sh | head -30
    # shellcheck disable=SC1091
    source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
    echo "-- 生效后 env --"
    env | grep -iE 'proxy|no_proxy' | head -10
  else
    echo "(未找到 /home/qch/env/set_proxy.sh)"
  fi
  echo

  echo "===== 2. 走代理的 DNS / 连通性 ====="
  PROXY_HTTP="${http_proxy:-${HTTP_PROXY:-}}"
  PROXY_HTTPS="${https_proxy:-${HTTPS_PROXY:-}}"
  echo "http_proxy=$PROXY_HTTP https_proxy=$PROXY_HTTPS"
  for h in download.nvidia.com developer.download.nvidia.com mirrors.aliyun.com; do
    getent hosts "$h" 2>/dev/null | head -1 || echo "DNS $h 失败"
  done
  echo

  echo "===== 3. 关键 URL 可达性（curl -I，走代理）====="
  for u in \
    "https://download.nvidia.com/XFree86/Linux-aarch64/595.84/NVIDIA-Linux-aarch64-595.84.run" \
    "https://download.nvidia.com/XFree86/Linux-aarch64/595.84/NVIDIA-Linux-aarch64-595.84.run.sha256sum" \
    "https://developer.download.nvidia.com/compute/cuda/repos/" \
    "https://mirrors.aliyun.com/openeuler/openEuler-24.03-LTS-SP3/OS/aarch64/" ; do
    code=$(curl -sIL --max-time 20 -o /dev/null -w '%{http_code} %{size_download} %{url_effective}' "$u" 2>&1)
    echo "$code  <- $u"
  done
  echo

  echo "===== 4. dnf 元数据（走代理，只读解析）====="
  timeout 40 dnf -y makecache 2>&1 | tail -8 || echo "(dnf makecache 失败)"
  timeout 25 dnf repolist 2>&1 | tail -12
  echo "-- aliyun 源配置 --"
  grep -rn -E 'aliyun|baseurl|metalink|mirrorlist' /etc/yum.repos.d/*.repo 2>/dev/null | head -15
  echo

  echo "===== 5. 装驱动环境（只读确认）====="
  echo "uname -r=$(uname -r)"
  echo "gcc=$(gcc --version 2>/dev/null | head -1)"
  echo "make=$(make --version 2>/dev/null | head -1)"
  echo "kernel-devel=$(ls /usr/src/kernels/ 2>/dev/null | head -3)"
  command -v dkms && dkms --version || echo "dkms 未安装（.run 可直接编模块，非必须）"
  command -v mokutil >/dev/null && mokutil --sb-state 2>&1 | head -3 || echo "mokutil 不存在"
  echo "-- 已加载 nouveau/其他显卡模块 --"
  lsmod 2>/dev/null | grep -iE 'nouveau|nvidia|ast|drm' | head -5 || echo "(无)"
  echo "-- /root /home 磁盘余量 --"
  df -h / /root /home 2>/dev/null | tail -4
  echo "-- 是否有现成驱动文件 --"
  ls -la /root/*.run /home/qch/*.run /root/transfer* 2>/dev/null | head -5 || echo "(无)"
  echo

  echo "### 完成：18132 代理与下载可达性"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
