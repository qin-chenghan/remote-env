#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。为新建 vLLM 0.23 环境做前置确认（不建容器、不拉镜像、不改任何现有容器）：
#   1) 代理脚本存在性与连通性（source /home/qch/env/set_proxy.sh；脚本内容不打印，只列变量名）；
#   2) vllm-ascend 在 quay.io 上有无 0.23.x 镜像标签（只查 tag 列表，不下载）；
#   3) 驱动与 CANN 版本（选镜像的兼容依据）；
#   4) 宿主 perf 能否采到容器内进程的 PMU 事件（用容器里一个只读 python 自旋做靶子）。
# 不碰 vllm-deepseek 容器；docker exec 只打到 sglang-serve-new，且只跑无害的 python 循环。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PROXY=/home/qch/env/set_proxy.sh
PCT="${PCT:-sglang-serve-new}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 新建 vLLM 0.23 环境：前置确认（只读）"

  echo
  echo "== 1. 代理脚本 =="
  ls -l "$PROXY" 2>&1
  echo "-- 只列变量名，不打印值 --"
  grep -oE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "$PROXY" 2>/dev/null | tr -d ' =' | sort -u
  echo "-- 不走代理：直连 quay.io --"
  timeout 15 curl -sS -o /dev/null -w 'quay.io http=%{http_code} time=%{time_total}s\n' \
    https://quay.io/v2/ 2>&1 || echo "直连 quay.io 失败"
  echo "-- 走代理：quay.io / github / pypi --"
  (
    set +x
    # shellcheck disable=SC1090
    source "$PROXY"
    for u in https://quay.io/v2/ https://github.com https://pypi.org/simple/; do
      timeout 20 curl -sS -o /dev/null -w "$u http=%{http_code} time=%{time_total}s\n" "$u" 2>&1 \
        || echo "$u 失败"
    done
  )

  echo
  echo "== 2. vllm-ascend 镜像标签（只查列表，不下载）=="
  (
    set +x
    # shellcheck disable=SC1090
    source "$PROXY"
    for repo in ascend/vllm-ascend; do
      echo "-- quay.io/$repo 中含 0.23 / 0.22 / nightly 的标签 --"
      curl -sS "https://quay.io/api/v1/repository/$repo/tag/?limit=100&onlyActiveTags=true" 2>/dev/null \
        | python3 -c '
import json, sys
try:
    tags = [t["name"] for t in json.load(sys.stdin)["tags"]]
except Exception as e:
    print("解析失败:", type(e).__name__, e); sys.exit(0)
print("标签总数:", len(tags))
for t in sorted(tags):
    if any(k in t for k in ("0.23", "0.22", "nightly", "latest")):
        print("  ", t)
'
      echo "-- 翻页取后续标签（最多 5 页）--"
      page=1
      while [ "$page" -le 5 ]; do
        curl -sS "https://quay.io/api/v1/repository/$repo/tag/?limit=100&onlyActiveTags=true&page=$page" 2>/dev/null \
          | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for t in d.get("tags", []):
    n = t["name"]
    if "0.23" in n or "0.22" in n:
        print("  ", n)
'
        page=$((page + 1))
      done
    done
  )

  echo
  echo "== 3. 驱动与 CANN（选镜像的兼容依据）=="
  cat /usr/local/Ascend/driver/version.info 2>/dev/null | grep -E "^(Version|package_version|compatible_version_fw|ascendhal_version)="
  ls -d /usr/local/Ascend/ascend-toolkit/*/ 2>/dev/null | tr '\n' ' '
  echo
  echo "-- 本地 vllm-ascend 镜像完整标签 --"
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -iE "vllm" | sort

  echo
  echo "== 4. 宿主 perf 采容器内进程 =="
  echo "-- perf_event_paranoid --"
  cat /proc/sys/kernel/perf_event_paranoid
  echo "-- 在 ${PCT} 里起一个 3 秒自旋的 python（只占 CPU，不碰 NPU）--"
  docker exec "$PCT" python3 -c "
import time
t = time.time()
x = 0
while time.time() - t < 3:
    x += 1
print('spin done', x)
" > /dev/null 2>&1 &
  EXEC_PID=$!
  sleep 0.8
  SPIN_PID="$(pgrep -f "time.time\(\) - t < 3" | head -1)"
  echo "宿主侧看到的自旋进程 pid=${SPIN_PID:-未找到}"
  if [ -n "${SPIN_PID:-}" ]; then
    echo "-- perf stat -p（cycles / instructions）--"
    perf stat -p "$SPIN_PID" -e cycles,instructions -- sleep 1 2>&1 | grep -E "cycles|instructions|Error|Permission|not supported" | head -6
    echo "-- IPC（同一进程，再采 1 秒）--"
    perf stat -p "$SPIN_PID" -- sleep 1 2>&1 | grep -E "instructions|cycles|ins per cycle" | head -4
  fi
  wait "$EXEC_PID" 2>/dev/null
  echo "-- 自旋进程已结束 --"

  echo
  echo "### 完成：以上均为只读探测；未建容器、未拉镜像、未改任何现有容器。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
