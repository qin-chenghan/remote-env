#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查 nvidia 内核模块编译失败原因（installer 日志 / make.log / 内核配置）。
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
  echo "### 只读：NVIDIA 内核模块编译失败原因"
  echo

  echo "===== 1. installer 日志列表 ====="
  ls -la /var/log/nvidia* /tmp/selfgz* 2>/dev/null | head -20
  echo

  echo "===== 2. /var/log/nvidia-installer.log ====="
  if [[ -f /var/log/nvidia-installer.log ]]; then
    echo "lines=$(wc -l < /var/log/nvidia-installer.log)"
    echo "-- 错误/编译相关 --"
    grep -n -iE 'error|fail|warning|KERNEL|cc1|unrecognized|incompatible|missing|not found|Kernel' \
      /var/log/nvidia-installer.log | tail -60
    echo "-- 尾部 100 行 --"
    tail -100 /var/log/nvidia-installer.log
  else
    echo "(无 /var/log/nvidia-installer.log)"
  fi
  echo

  echo "===== 3. 临时构建目录 / make.log ====="
  find /tmp /var/tmp /var/log -maxdepth 4 \( -iname '*nvidia*' -o -iname 'make.log' \) 2>/dev/null | head -20
  for f in $(find /tmp /var/tmp -maxdepth 5 -iname '*.log' -path '*NVIDIA*' 2>/dev/null | head -10); do
    echo "--- $f"; tail -60 "$f"
  done 2>/dev/null || true
  echo

  echo "===== 4. 内核构建环境 ====="
  uname -r
  ls -la /usr/src/kernels/ 2>/dev/null
  gcc --version | head -1
  make --version | head -1
  echo "-- 内核构建配置 --"
  KCFG=/usr/src/kernels/$(uname -r)/.config
  grep -E 'CONFIG_CC_VERSION|CONFIG_MODULE_SIG|CONFIG_CC_IS|CONFIG_LOCALVERSION|CONFIG_PREEMPT|CONFIG_RETPOLINE' "$KCFG" 2>/dev/null | head -20
  echo "-- build 链接 --"
  ls -la /lib/modules/$(uname -r)/build /lib/modules/$(uname -r)/source 2>/dev/null
  echo "-- Module.symvers / vmlinux --"
  ls -la /usr/src/kernels/$(uname -r)/Module.symvers 2>/dev/null || echo "no Module.symvers"
  echo "-- 内核 taint / 其他 GPU 模块加载 --"
  lsmod | grep -E '^(nouveau|nvidia|hibmc|drm)' | head -10

  echo
  echo "### 完成：编译失败原因探测"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
