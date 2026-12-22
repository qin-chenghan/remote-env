#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。排查 vllm 版本（0.30 vs fork 需要的 0.34）与 8144 端口占用。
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
  echo "### script: 132 只读排查 vllm 版本与 8144 端口占用"
  echo

  echo "== 1. 8144 端口占用（宿主 & 容器） =="
  (ss -ltnp 2>/dev/null | grep -E ':8144\b' || echo "(host ss 无 8144)") | head -5
  timeout 10 docker exec cpu_moe bash -lc "ss -ltnp 2>/dev/null | grep -E ':8144\b' || echo '(container ss 无 8144)'; curl --noproxy '*' -fsS http://127.0.0.1:8144/health 2>&1 | head -3; echo; curl --noproxy '*' -fsS http://127.0.0.1:8144/v1/models 2>&1 | head -c 300" 2>&1 | head -20

  echo
  echo "== 2. 容器内所有 python 环境的 vllm 版本 =="
  timeout 15 docker exec cpu_moe bash -lc '
    for py in /usr/local/python3.11.10/bin/python3 $(command -v python3) /usr/bin/python3; do
      [ -x "$py" ] || continue
      echo "-- $py --"
      $py - <<"PY" 2>&1 | head -5
try:
    import vllm, os
    print("vllm", vllm.__version__, os.path.dirname(vllm.__file__))
except Exception as e:
    print("ERR", type(e).__name__, e)
PY
    done
    echo "-- find other vllm installs --"
    ls -d /usr/local/python*/lib/python*/site-packages/vllm /opt/*/lib/python*/site-packages/vllm /root/*/lib/python*/site-packages/vllm 2>/dev/null | head -10
  ' 2>&1 | head -40

  echo
  echo "== 3. 其它容器的镜像/是否含 vllm 0.34 =="
  timeout 10 docker ps -a --format '{{.Names}}\t{{.Image}}' 2>/dev/null | head -25

  echo
  echo "== 4. vllm 0.30 的 sched.output 有哪些符号 =="
  timeout 10 docker exec cpu_moe bash -lc '
    grep -n "^class \|^def \|^@dataclass" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/v1/core/sched/output.py | head -30
    echo "-- vllm_version_is in fork utils --"
    sed -n 800,820p /home/qch/moe-offload/vllm-ascend/vllm_ascend/utils.py
  ' 2>&1 | head -40

  echo
  echo "== 5. fork 在 0.30 上会碰到的版本分叉（0.34.0 相关代码） =="
  timeout 10 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    grep -rn "vllm_version_is(\"0.34.0\")" vllm_ascend --include="*.py" | wc -l
    grep -rn "IterationDetails" vllm_ascend --include="*.py" | head -10
  ' 2>&1 | head -20

  echo
  echo "== 6. dsv4_1 栈用的 vllm 版本提示 =="
  grep -n "VLLM_VERSION\|VLLM_USE_V2\|0.34" /data/l00955465/dsv4_1/run_dsv41_offload.sh 2>/dev/null | head -10

  echo
  echo "### 完成：版本/端口排查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
