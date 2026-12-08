#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。第三轮：拆 vllm::moe_forward_shared / mla_forward 的排队等待，
#       量化 enqueue->dequeue 延迟、sync 拷贝、动态量化开销。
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

# flow 事件的 id 映射：s=开始 f=结束
flow = collections.defaultdict(dict)
for e in ev:
    if e.get("ph") in ("s", "f") and e.get("id") is not None:
        flow[e["id"]][e["ph"]] = e
durs = []
for fid, d in flow.items():
    if "s" in d and "f" in d:
        durs.append(num(d["f"].get("ts")) - num(d["s"].get("ts")))
durs = [x for x in durs if x > 0]
durs.sort()
print("== enqueue->dequeue (flow s/f 配对) ==")
print("  配对数 %d" % len(durs))
if durs:
    print("  中位 %.1f us  p90 %.1f  p99 %.1f  max %.1f  合计 %.3f s"
          % (durs[len(durs) // 2], durs[int(len(durs) * 0.9)], durs[int(len(durs) * 0.99)],
             durs[-1], sum(durs) / 1e6))

by_tid = collections.defaultdict(list)
for e in xs:
    by_tid[e.get("tid")].append(e)
for t in by_tid:
    by_tid[t].sort(key=lambda e: (e["_s"], -e["_e"]))

INCL = collections.defaultdict(float)
CNT = collections.Counter()
for e in xs:
    INCL[e["name"]] += e["_e"] - e["_s"]
    CNT[e["name"]] += 1


def children(lst, e):
    kids = [c for c in lst if c["_s"] >= e["_s"] and c["_e"] <= e["_e"] and c is not e]
    kids.sort(key=lambda c: (c["_s"], -c["_e"]))
    out, cur = [], -1e30
    for c in kids:
        if c["_s"] >= cur:
            out.append(c)
            cur = c["_e"]
    return out


# 以样本步为窗口统计：某个算子的“inclusive 里有主线程 CPU 子事件覆盖多少，剩余即设备等待”
print("\n== 关键算子的设备等待占比（样本步内）==")
targets = ["vllm::moe_forward_shared", "vllm::mla_forward"]
lst = by_tid.get(50929, [])
sample = [e for e in lst if e["name"] == "npu_fx_compiler inference"]
if len(sample) > 380:
    step = sample[380]
    win = [e for e in lst if e["_s"] >= step["_s"] and e["_e"] <= step["_e"]]
    for name in targets:
        hits = [e for e in win if e["name"] == name]
        if not hits:
            continue
        tot = sum(e["_e"] - e["_s"] for e in hits)
        cov = 0.0
        for e in hits:
            cov += sum(c["_e"] - c["_s"] for c in children(win, e))
        print("  %-28s 合计 %8.3f ms, 子事件覆盖 %8.3f ms (%.1f%%), 等待 %8.3f ms (%.1f%%)"
              % (name, tot / 1e3, cov / 1e3, 100 * cov / tot if tot else 0,
                 (tot - cov) / 1e3, 100 * (tot - cov) / tot if tot else 0))

print("\n== vllm::moe_forward_shared 内部 Top ==")
hits = [e for e in xs if e["name"] == "vllm::moe_forward_shared"]
if hits:
    agg = collections.defaultdict(lambda: [0, 0.0])
    for e in hits[:50]:
        t = e.get("tid")
        l = by_tid[t]
        for c in children(l, e):
            agg[c["name"]][0] += 1
            agg[c["name"]][1] += c["_e"] - c["_s"]
    for n, (c, d) in sorted(agg.items(), key=lambda x: -x[1][1])[:12]:
        print("  %8.3f ms %6d 次 avg %8.1f us  %s" % (d / 1e3, c, d / c, str(n)[:80]))

print("\n== 同步/device 拷贝相关 ==")
for n in ("Event::synchronize", "aten::copy_", "aten::_to_copy", "aten::to",
          "npu::npu_dynamic_mx_quant", "Dequeue@aclnnDynamicMxQuantV3",
          "npu::npu_quant_matmul", "npu::npu_rms_norm", "npu::npu_add_rms_norm_bias"):
    if CNT[n]:
        print("  %-32s %7d 次  incl %8.3f s" % (n, CNT[n], INCL[n] / 1e6))

print("\n== aten::copy_ 的 device 推断（用同名 X 事件的 fwd/tid）==")
cp = [e for e in xs if e["name"] == "aten::copy_"]
d = collections.Counter((e.get("tid"), (e.get("args") or {}).get("Fwd thread id")) for e in cp)
print("  (tid, Fwd thread id) 分布 Top8: %s" % d.most_common(8))

print("\n== 每步（中位 4.7ms）里耗时 >100us 的算子 ==")
if len(sample) > 380:
    step = sample[381]
    rows = [e for e in lst if e["_s"] >= step["_s"] and e["_e"] <= step["_e"]]
    rows.sort(key=lambda e: -(e["_e"] - e["_s"]))
    for e in rows[:25]:
        print("  %8.3f ms  %s" % ((e["_e"] - e["_s"]) / 1e3, str(e["name"])[:90]))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
