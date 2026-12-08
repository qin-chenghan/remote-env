#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（最多新增一个镜像）**。把下载放到后台，不随终端断开而中断。
#   上一轮下载进行到 0.54 GB 后中断，且下载目录被清掉：主脚本被重复执行时，
#   开头的临时目录清理与下载脚本的中断重试叠加在一起。
#   现在：
#   1) 主脚本只负责启动后台任务并立即返回；已在运行则不重复启动；
#   2) 后台任务经代理从镜像站下载 16 层、校验、打包、docker load、读版本、清理；
#   3) 下载过程只追加写 /home/qch/images/pull.log；已下完的层在重试时保留。
#   查看进度：cat /home/qch/images/pull.log（不会触发任何清理或新的下载）。
#   不改 Docker 配置、不重启守护进程、不碰任何现有容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IMGDIR="${IMGDIR:-/home/qch/images}"
PULLLOG="$IMGDIR/pull.log"
LOCK="$IMGDIR/pull.pid"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 后台下载并导入 vllm-ascend v0.23.0-openeuler"

  mkdir -p "$IMGDIR"

  if docker images --format '{{.Repository}}:{{.Tag}}' | grep -qx "quay.io/ascend/vllm-ascend:v0.23.0-openeuler"; then
    echo "镜像已存在，无需下载"; exit 0
  fi

  if [ -f "$LOCK" ] && kill -0 "$(cat "$LOCK")" 2>/dev/null; then
    echo "后台下载已在运行（pid=$(cat "$LOCK")），不重复启动。"
    echo "进度：tail -5 $PULLLOG"
    exit 0
  fi

  # 后台任务：完全脱离当前会话，输出只写 pull.log
  setsid bash -c '
    set -u
    IMGDIR="'"$IMGDIR"'"
    DIR="'"$DIR"'"
    TAR="$IMGDIR/vllm-ascend-v0.23.0-openeuler.tar"
    IMAGE=quay.io/ascend/vllm-ascend:v0.23.0-openeuler
    cd "$IMGDIR"
    {
      echo "=== 后台下载开始 $(date "+%F %T") pid=$$ ==="
      set +x
      source /home/qch/env/set_proxy.sh
      export PULL_INSECURE_PROXY=1
      for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        echo "--- 第 $attempt 次尝试 $(date "+%T") ---"
        python3 "$DIR/pmu/image_pull.py" --registry quay.nju.edu.cn --image "$IMAGE" \
          --out "$TAR" --arch arm64 && break
        echo "本次尝试未完成，60 秒后继续（已下完的层会保留）"
        sleep 60
      done
      [ -s "$TAR" ] || { echo "PULL_FAILED：多次尝试后仍未下载完成 $(date "+%F %T")"; exit 1; }
      echo "--- 下载完成，导入 Docker $(date "+%T") ---"
      docker load -i "$TAR" && echo "LOAD_OK $IMAGE" || { echo "LOAD_FAILED"; exit 1; }
      docker images --format "{{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.ID}}" | grep -x "$IMAGE*"
      echo "--- 镜像内版本 ---"
      docker run --rm --entrypoint python3 "$IMAGE" -c "
import importlib.metadata as md, sys
for n in (\"vllm\",\"vllm-ascend\",\"torch\",\"torch-npu\",\"transformers\"):
    try: print(f\"{n:14s}\", md.version(n))
    except Exception: print(f\"{n:14s} MISSING\")
print(\"python\", sys.version.split()[0])
" 2>&1 | head -10
      rm -rf "$TAR" "${TAR%.tar}.tar.blobs" "$IMGDIR/pull.pid"
      echo "=== 全部完成 $(date "+%F %T") ==="
    } >> "'"$PULLLOG"'" 2>&1
  ' < /dev/null > /dev/null 2>&1 &
  sleep 2
  BP=$(pgrep -f "image_pull\.py --registry quay\.nju\.edu\.cn" | head -1)
  [ -n "$BP" ] && echo "$BP" > "$LOCK"
  echo "后台下载已启动（下载进程 pid=${BP:-未知}）。"
  echo "进度：tail -5 $PULLLOG"
  echo "日志：$PULLLOG"
  echo
  tail -5 "$PULLLOG" 2>/dev/null

  echo
  echo "### 完成：后台任务在运行。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
