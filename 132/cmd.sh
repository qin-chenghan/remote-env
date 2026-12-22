#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读、精简。只查上一轮未确认的点，不再重复硬件全量探测。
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
  echo "### script: 132 增量只读检查（容器内版本 / 源码状态 / 构建产物）"
  echo

  echo "== 1. 容器 cpu_moe 内 torch / torch_npu / vllm 版本 =="
  if command -v docker >/dev/null 2>&1 && timeout 5 docker inspect cpu_moe >/dev/null 2>&1; then
    timeout 30 docker exec cpu_moe bash -lc '
      python3 - <<"PY"
import importlib
for m in ("torch", "torch_npu", "vllm", "vllm_ascend"):
    try:
        mod = importlib.import_module(m)
        print(m, getattr(mod, "__version__", "?"))
    except Exception as e:
        print(m, "ERR", type(e).__name__, e)
PY
    ' 2>&1 | head -20 || echo "(docker exec 失败)"
  else
    echo "(容器 cpu_moe 不存在)"
  fi

  echo
  echo "== 2. 模型目录候选（只读） =="
  for p in /data/codex-models /data/l00955465 /home/share; do
    echo "-- $p --"
    ls -ld "$p" 2>/dev/null | head -3 || echo "(不存在)"
    ls "$p" 2>/dev/null | head -15 || true
  done
  timeout 5 find /data -maxdepth 3 -type d -iname "*DeepSeek*" 2>/dev/null | head -10 || true

  echo
  echo "== 3. work/native-current-v2 内的版本/来源信息 =="
  for f in source_manifest.json reuse_manifest.json ascend_artifacts_manifest.json; do
    p="/data/l00955465/cpu_moe/work/native-current-v2/$f"
    [[ -f "$p" ]] && { echo "-- $f --"; head -c 2000 "$p"; echo; }
  done

  echo
  echo "== 4. vllm-ascend 工作区是否干净 / 有未提交改动 =="
  git -C /data/l00955465/cpu_moe/vllm-ascend status --porcelain 2>&1 | head -20 || true
  git -C /data/l00955465/cpu_moe/cpu_moe_compute status --porcelain 2>&1 | head -20 || true

  echo
  echo "### 完成：132 增量只读检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
