#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。看 opt 相关条件：venv / 插件 / litehost_perf 其余脚本 / 基线脚本余下部分 / lite_cases.txt。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
Z=/home/z00992651

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：opt 条件检查（venv/插件/脚本）"
  echo

  echo "===== 1. venv 与 python ====="
  ls -la $Z/opt 2>/dev/null
  echo "-- corex311 --"
  ls -la $Z/opt/corex311 2>/dev/null | head -20
  echo "-- corex311 pip list vllm/torch --"
  $Z/opt/corex311/bin/python -c "import vllm, torch; print('vllm', vllm.__version__, vllm.__file__); print('torch', torch.__version__)" 2>&1 | tail -4
  $Z/opt/corex311/bin/pip list 2>/dev/null | grep -iE "vllm|torch|corex|iluvatar|numpy|mimalloc|hugetext" | head -20
  echo "-- 其他 python / PGO venv --"
  ls -d /home/*/opt/*venv* /home/*/opt/*corex* /opt/* 2>/dev/null | head -20
  find /home -maxdepth 4 -type d \( -name "*cpython*vllm*" -o -name "*pgo*" -o -name "*PGO*" \) 2>/dev/null | head -10

  echo
  echo "===== 2. lite_cases.txt 与基线脚本余下部分 ====="
  echo "-- lite_cases.txt --"
  cat $Z/lite_cases.txt 2>/dev/null
  echo "-- vllmBench_lite.sh 80-400 行 --"
  sed -n 80,400p $Z/litehost_perf/vllmBench_lite.sh 2>/dev/null

  echo
  echo "===== 3. litehost_perf 其他脚本 ====="
  for f in performance-env.sh scalar-item-env.sh run_ladder.sh run_next.sh run_diagnostic.sh; do
    echo "---- $f ----"
    cat $Z/litehost_perf/$f 2>/dev/null | head -120
  done

  echo
  echo "===== 4. 插件 / opt 依赖搜索 ====="
  find /home $Z /opt /usr/local -maxdepth 5 -type d \( -name "prefill_fuse" -o -name "qkkv" -o -name "hugetext" -o -name "mimalloc" -o -name "plugins" \) 2>/dev/null | head -20
  find / -maxdepth 4 -name "libmimalloc*.so*" 2>/dev/null | head -10
  find /home $Z -maxdepth 4 -name "*.so" 2>/dev/null | grep -iE "hugetext|mimalloc|prefill|qkkv|litehost" | head -20
  echo "-- vendor --"
  ls -la $Z/vendor 2>/dev/null | head -20
  echo "-- litehost_perf/docs --"
  ls -la $Z/litehost_perf/docs 2>/dev/null | head -20

  echo
  echo "===== 5. 基线结果: 9-case summary 对照 ====="
  for d in $Z/vllmBench/litehost_case_*; do
    f="$d/summary.csv"
    [ -f "$f" ] || continue
    n=$(wc -l < "$f")
    echo "== $(basename $d) lines=$n =="
    if [ "$n" -ge 10 ]; then head -1 "$f"; sed -n 2,10p "$f" | cut -d, -f2,6,8,11; fi
  done 2>/dev/null | head -120

  echo
  echo "===== 6. vllm 0.23.0 是否有 host_opt / plugin 机制 ====="
  $Z/opt/corex311/bin/python - <<'PY' 2>&1 | tail -20
import vllm, inspect, os
root = os.path.dirname(vllm.__file__)
print("vllm root:", root)
for kw in ("VLLM_HOST_OPT", "host_opt", "compact_greedy", "sample_logits_cudagraph", "slot_native"):
    hits = []
    for dirpath, _, files in os.walk(root):
        for fn in files:
            if fn.endswith(".py"):
                p = os.path.join(dirpath, fn)
                try:
                    if kw in open(p, "r", errors="ignore").read():
                        hits.append(os.path.relpath(p, root))
                except Exception:
                    pass
    print(kw, "->", hits[:8], "count", len(hits))
PY

  echo
  echo "### 完成：opt 条件检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
