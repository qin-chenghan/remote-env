#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。读 184 上几个候选的总结文档，看是否有包含 32 数据的。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：读候选总结文档"

  for f in /home/qch/analysis/litehost_all.md \
           /home/qch/analysis/litehost_tshg.md \
           /home/qch/analysis/litehost_184_vs_203.md \
           /home/qch/tmp/203summary.md \
           /home/qch/analysis/listhost_perf/base_vs_opt.md \
           /home/qch/transfer/cpu主频.md \
           /home/qch/analysis/184_vs_203_vllm_topdown_对比.md ; do
    echo
    echo "================ $f ================"
    if [ -f "$f" ]; then
      echo "[大小 $(wc -c < "$f") 字节, 时间 $(stat -c '%y' "$f" | cut -d. -f1)]"
      cat "$f"
    else
      echo "(不存在)"
    fi
  done

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo; echo "### exit: $rc"; echo "### log: $OUT"; exit "$rc"
