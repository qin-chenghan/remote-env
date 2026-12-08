#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。第二轮：展开 npu_fx_compiler inference 的子调用、步结构、
#       队列等待延迟、分配器开销。只回传统计。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TRACE=/home/qch/docs/trace/trace_view.json

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  python3 - "$TRACE" <<'PY'
import collections
import json
import statistics
import sys

with open(sys.argv[1]) as f:
    ev = json.load(f)
if isinstance(ev, dict):
    ev = ev["traceEvents"]


def num(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return 0.0


xs = [e for e in ev if e.get("ph") == "X" and "dur" in e]
for e in xs:
    e["_s"] = num(e.get("ts"))
    e["_e"] = e["_s"] + num(e.get("dur"))

by_tid = collections.defaultdict(list)
for e in xs:
    by_tid[e.get("tid")].append(e)
for t in by_tid:
    by_tid[t].sort(key=lambda e: (e["_s"], -e["_e"]))

# ---- 1. 每个名字的 inclusive ----
incl = collections.defaultdict(float)
cnt = collections.Counter()
for e in xs:
    incl[e["name"]] += e["_e"] - e["_s"]
    cnt[e["name"]] += 1
print("== inclusive Top15 ==")
for n, d in sorted(incl.items(), key=lambda x: -x[1])[:15]:
    print("  %9.3f s %6.1f%% %7d 次 avg %8.1f us  %s"
          % (d / 1e6, 100 * d / sum(incl.values()), cnt[n], d / cnt[n], str(n)[:80]))

# ---- 2. npu_fx_compiler inference 的直接子调用 ----
TARGET = "npu_fx_compiler inference"
print("\n== %s 的直接子调用 ==" % TARGET)
for tid, lst in by_tid.items():
    for i, e in enumerate(lst):
        if e["name"] != TARGET:
            continue
        kids = [c for c in lst if c["_s"] >= e["_s"] and c["_e"] <= e["_e"] and c is not e]
        # 只取最外层孩子
        kids.sort(key=lambda c: (c["_s"], -c["_e"]))
        outer = []
        cur_end = -1
        for c in kids:
            if c["_s"] >= cur_end:
                outer.append(c)
                cur_end = c["_e"]
        agg = collections.defaultdict(lambda: [0, 0.0])
        for c in outer:
            agg[c["name"]][0] += 1
            agg[c["name"]][1] += c["_e"] - c["_s"]
        cov = sum(v[1] for v in agg.values())
        dur = e["_e"] - e["_s"]
        print("\n  [样本 tid=%s idx=%d] 总 %.3f ms, 直接子调用覆盖 %.3f ms (%.1f%%), 自身 %.3f ms"
              % (tid, i, dur / 1e3, cov / 1e3, 100 * cov / dur if dur else 0, (dur - cov) / 1e3))
        for n, (c, d) in sorted(agg.items(), key=lambda x: -x[1][1])[:12]:
            print("      %8.3f ms  %5d 次  avg %8.1f us  %s" % (d / 1e3, c, d / c, str(n)[:80]))
        break
    else:
        continue
    break

# ---- 3. 步结构：相邻 npu_fx_compiler inference 起点间隔 ----
starts = collections.defaultdict(list)
for tid, lst in by_tid.items():
    for e in lst:
        if e["name"] == TARGET:
            starts[tid].append(e["_s"])
for tid, s in starts.items():
    s.sort()
    periods = [(s[i + 1] - s[i]) / 1e3 for i in range(len(s) - 1)]
    if not periods:
        continue
    periods_sorted = sorted(periods)
    med = periods_sorted[len(periods_sorted) // 2]
    print("\n== 步结构 tid=%s: %d 个 %s，中位间隔 %.3f ms，min %.3f，max %.3f"
          % (tid, len(s), TARGET, med, periods_sorted[0], periods_sorted[-1]))
    buckets = collections.Counter()
    for p in periods:
        buckets[int(p // 5) * 5] += 1
    for b in sorted(buckets):
        print("   %3d-%3d ms: %d" % (b, b + 5, buckets[b]))

# ---- 4. 一步内的 CPU 工作量（取中位步）----
print("\n== 一步内的 CPU 算子（取一个中位步）==")

# ---- 5. 队列等待 enqueue_to_dequeue ----
flows = [e for e in ev if e.get("name") == "enqueue_to_dequeue"]
fdur = [num(e.get("dur")) for e in flows if e.get("ph") == "X"]
print("\n== enqueue_to_dequeue ==")
print("  事件 %d（X 形态 %d）" % (len(flows), len(fdur)))
if fdur:
    fdur.sort()
    print("  中位 %.1f us, p90 %.1f us, p99 %.1f us, max %.1f us, 合计 %.3f s"
          % (fdur[len(fdur) // 2], fdur[int(len(fdur) * 0.9)], fdur[int(len(fdur) * 0.99)],
             fdur[-1], sum(fdur) / 1e6))

# ---- 6. 分配器 ----
print("\n== 分配器/空张量 ==")
for n in ("empty_tensor", "aten::empty", "aten::empty_strided", "aten::as_strided"):
    if cnt[n]:
        print("  %-22s %7d 次  self 口径见上一轮" % (n, cnt[n]))

# ---- 7. copy 方向 ----
print("\n== aten::copy_ 的 args 抽样 ==")
c = [e for e in xs if e["name"] == "aten::copy_"][:3]
for e in c:
    print("  dur %.1f us args %s" % ((e["_e"] - e["_s"]) / 1e3,
                                     {k: v for k, v in (e.get("args") or {}).items()}))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
