#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只在 /home/qch 下）**。修 Qwen vLLM 冒烟的根因：
#   vLLM 运行时要编译 cuda_utils.c，缺 Python.h（没装 python3-devel）。
#   不装系统包：下载 python3-devel rpm → 解包到 /home/qch/python3-devel-root
#   → 在 venv sitecustomize.py 设 CPATH（gcc 子进程继承）→ 重跑 Qwen 冒烟验证。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
DEVEL_ROOT=/home/qch/python3-devel-root
DEVEL_RPM_URL_BASE="https://mirrors.aliyun.com/openeuler/openEuler-24.03-LTS-SP3/OS/aarch64/Packages"
CA_PEM=/home/qch/env/proxy_ca.pem

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：/home/qch 下补 python3 头文件（解包 python3-devel rpm + CPATH）"
  echo

  echo "===== 0. 现状 ====="
  rpm -q python3 python3-devel 2>&1 | head -4
  PYVER_FULL=$(rpm -q python3 --qf '%{VERSION}-%{RELEASE}\n' 2>/dev/null | head -1)
  echo "python3 rpm: ${PYVER_FULL:-unknown}"
  ls /usr/include/python3.11/Python.h 2>&1 | head -1
  "$VENV_VLLM/bin/python" -c 'import sysconfig; print("include:", sysconfig.get_paths()["include"])' 2>&1 | tail -1
  echo

  echo "===== 1. 下载 python3-devel rpm（走代理，只用 /home/qch）====="
  mkdir -p "$DEVEL_ROOT" /home/qch/transfer
  RPM_LOCAL="${DEVEL_ROOT}/python3-devel-${PYVER_FULL:-3.11.6-20.oe2403sp3}.aarch64.rpm"
  if [[ -s "$RPM_LOCAL" ]]; then
    echo "已有 $RPM_LOCAL"
  else
    # shellcheck disable=SC1091
    source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
    export SSL_CERT_FILE="$CA_PEM" CURL_CA_BUNDLE="$CA_PEM"
    # 版本若与 rpm 库不同，从镜像目录列表里找匹配的
    URL="$DEVEL_RPM_URL_BASE/python3-devel-${PYVER_FULL}.aarch64.rpm"
    echo "try $URL"
    curl -fL --max-time 300 -o "$RPM_LOCAL" "$URL" 2>&1 | tail -2 || echo "curl_rc=$?"
    [[ -s "$RPM_LOCAL" ]] || {
      echo "按版本没找到，抓列表找 python3-devel"
      curl -sL --max-time 60 "$DEVEL_RPM_URL_BASE/" | grep -oE 'python3-devel-[0-9][^"]*\.aarch64\.rpm' | sort -u | tail -5 | tee /tmp/pydevel_list.txt
      ALT=$(head -1 /tmp/pydevel_list.txt)
      echo "use ALT=$ALT"
      curl -fL --max-time 300 -o "$RPM_LOCAL" "$DEVEL_RPM_URL_BASE/$ALT" 2>&1 | tail -2 || true
    }
  fi
  ls -la "$RPM_LOCAL" 2>&1
  echo

  echo "===== 2. 解包到 /home/qch/python3-devel-root（不装系统包）====="
  if [[ -s "$RPM_LOCAL" ]]; then
    cd "$DEVEL_ROOT"
    rpm2cpio "$RPM_LOCAL" 2>/dev/null | cpio -idmu 2>&1 | tail -3
    echo "rpm2cpio_rc=$?"
  fi
  find "$DEVEL_ROOT" -name Python.h 2>/dev/null | head -3
  find "$DEVEL_ROOT" -maxdepth 5 -name '*.so*' 2>/dev/null | head -5
  INC_DIR=$(dirname "$(find "$DEVEL_ROOT" -name Python.h | head -1)" 2>/dev/null)
  echo "INC_DIR=$INC_DIR"
  [[ -n "$INC_DIR" ]] || { echo "!! 没找到头文件，中止"; exit 11; }
  echo

  echo "===== 3. venv sitecustomize 设 CPATH（gcc 子进程继承）====="
  SP=$("$VENV_VLLM/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
  echo "site-packages=$SP"
  cat > "$SP/sitecustomize.py" <<EOF
# 18132: 提供 Python.h（python3-devel 解包在 /home/qch 下，不装系统包）
import os
_cp = os.environ.get("CPATH", "")
_p = "${INC_DIR}"
if _p not in _cp.split(":"):
    os.environ["CPATH"] = (_cp + ":" + _p) if _cp else _p
EOF
  echo "written $SP/sitecustomize.py"
  "$VENV_VLLM/bin/python" -c 'import os; print("CPATH=", os.environ.get("CPATH"))'
  echo

  echo "===== 4. 验证头文件可编译 ====="
  printf '#include <Python.h>\nint main(){return 0;}\n' > /home/qch/_pyh_test.c
  gcc -c /home/qch/_pyh_test.c -o /home/qch/_pyh_test.o -I"$INC_DIR" 2>&1 | tail -3
  echo "gcc_rc=$?"
  rm -f /home/qch/_pyh_test.c /home/qch/_pyh_test.o
  echo

  echo "===== 5. 重跑 Qwen3-0.6B 冒烟（venv-vllm, GPU）====="
  mkdir -p /home/qch/tmp
  cd /home/qch
  timeout 900 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp \
    "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen 2>&1 | tail -30
  echo "qwen_rc=${PIPESTATUS[0]}"
  echo
  echo "### 完成：CPATH 修复 + Qwen 冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
