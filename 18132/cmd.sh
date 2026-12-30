#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。上轮 python3-devel rpm 从阿里云下 300s 超时只拿到 6.5MB（残缺），
#   解包不完整缺 pyconfig-64.h。改用 SJTU 镜像（实测 2.6MB/s）续传完整 rpm，重解包，重跑 Qwen 冒烟。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
DEVEL_ROOT=/home/qch/python3-devel-root
RPM_NAME=python3-devel-3.11.6-20.oe2403sp3.aarch64.rpm
RPM_LOCAL="$DEVEL_ROOT/$RPM_NAME"
CA_PEM=/home/qch/env/proxy_ca.pem
URLS=(
  "https://mirror.sjtu.edu.cn/openeuler/openEuler-24.03-LTS-SP3/OS/aarch64/Packages/$RPM_NAME"
  "https://mirrors.tuna.tsinghua.edu.cn/openeuler/openEuler-24.03-LTS-SP3/OS/aarch64/Packages/$RPM_NAME"
  "https://mirrors.aliyun.com/openeuler/openEuler-24.03-LTS-SP3/OS/aarch64/Packages/$RPM_NAME"
)

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：拉完整 python3-devel rpm（SJTU 镜像，续传）→ 重解包 → 重跑 Qwen 冒烟"
  echo

  echo "===== 0. 现状 ====="
  ls -la "$RPM_LOCAL" 2>/dev/null || echo "(无 rpm)"
  ls -la "$DEVEL_ROOT/usr/include/python3.11/" 2>/dev/null | head -8
  echo "-- 缺什么 --"
  ls "$DEVEL_ROOT/usr/include/python3.11/pyconfig-64.h" 2>&1 | head -1
  echo

  echo "===== 1. 续传完整 rpm（SJTU 优先）====="
  mkdir -p "$DEVEL_ROOT"
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  export SSL_CERT_FILE="$CA_PEM" CURL_CA_BUNDLE="$CA_PEM" REQUESTS_CA_BUNDLE="$CA_PEM"
  echo "start size: $(stat -c %s "$RPM_LOCAL" 2>/dev/null || echo 0)"
  for u in "${URLS[@]}"; do
    echo "-- try $u"
    curl -fL --retry 3 --retry-delay 3 --max-time 600 -C - -o "$RPM_LOCAL" "$u" 2>&1 | tail -2
    rc=$?
    sz=$(stat -c %s "$RPM_LOCAL" 2>/dev/null || echo 0)
    echo "curl_rc=$rc size=$sz"
    # rpm 完整大小 ~17.6MB；大于 17MB 就当完整
    if [[ $sz -ge 17000000 ]]; then echo "rpm ok"; break; fi
  done
  ls -la "$RPM_LOCAL"
  echo

  echo "===== 2. 清旧解包 → 重新解包到 /home/qch/python3-devel-root ====="
  rm -rf "$DEVEL_ROOT/usr" 2>/dev/null || true
  cd "$DEVEL_ROOT"
  rpm2cpio "$RPM_LOCAL" 2>/dev/null | cpio -idmu 2>&1 | tail -2
  echo "cpio_rc=$?"
  INC_DIR="$DEVEL_ROOT/usr/include/python3.11"
  ls -la "$INC_DIR/Python.h" "$INC_DIR/pyconfig-64.h" 2>&1 | head -3
  echo "INC_DIR=$INC_DIR"
  echo

  echo "===== 3. 验证头文件（gcc 编译 + CPATH）====="
  cat > /home/qch/_pyh_test.c <<'EOF'
#include <Python.h>
int main(void) { return 0; }
EOF
  CPATH="$INC_DIR" gcc -c /home/qch/_pyh_test.c -o /home/qch/_pyh_test.o 2>&1 | tail -3
  echo "gcc_rc=$?"
  rm -f /home/qch/_pyh_test.c /home/qch/_pyh_test.o
  echo

  echo "===== 4. sitecustomize 的 CPATH 确认 ====="
  SP=$("$VENV_VLLM/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
  cat "$SP/sitecustomize.py" 2>/dev/null || echo "(无 sitecustomize)"
  "$VENV_VLLM/bin/python" -c 'import os; print("CPATH=", os.environ.get("CPATH"))'
  echo

  echo "===== 5. 重跑 Qwen3-0.6B 冒烟 ====="
  mkdir -p /home/qch/tmp
  cd /home/qch
  timeout 900 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp \
    "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen 2>&1 | tail -30
  echo "qwen_rc=${PIPESTATUS[0]}"
  echo
  echo "### 完成：完整 rpm + Qwen 冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
