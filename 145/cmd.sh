#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。回到 trace 本身：对比 mock 纯 CPU trace 与真实 GPU trace 的结构差异。
#   1) 进程/线程全貌（有没有多 rank、有没有 worker）
#   2) 三种不同长度步的内部构成（4.7ms / 12ms / 250ms）
#   3) 是否有 prefill/decode 标记、是否有多流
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

print("== 1. 进程 / 线程全貌 ==")
pids = collections.Counter(e.get("pid") for e in ev)
for p, c in pids.most_common():
    print("  pid=%s events=%d" % (p, c))
tids = collections.Counter((e.get("pid"), e.get("tid")) for e in xs)
for (p, t), c in tids.most_common(10):
    print("  (pid=%s, tid=%s) X事件=%d" % (p, t, c))

print("\n== 是否有设备侧/图相关的名字 ==")
kw = ("kernel", "Kernel", "graph", "Graph", "memcpy", "memset", "aicore", "AICore",
      "hcom", "HCCL", "allreduce", "AllReduce", "npu_stream", "Stream")
hit = collections.Counter()
for e in ev:
    n = str(e.get("name") or "")
    for k in kw:
        if k in n:
            hit[n[:70]] += 1
            break
if hit:
    for n, c in hit.most_common(15):
        print("  %6d  %s" % (c, n))
else:
    print("  （无）")

print("\n== 名字里是否带 prefill / decode / chunk 线索 ==")
hint = collections.Counter()
for e in xs:
    n = str(e.get("name") or "").lower()
    for k in ("prefill", "decode", "chunk", "mixed", "extend"):
        if k in n:
            hint[k] += 1
            break
print("  %s" % (dict(hint) or "（无）"))

print("\n== 2. 逐步构成（挑三种长度各一步）==")
by_tid = collections.defaultdict(list)
for e in xs:
    by_tid[e.get("tid")].append(e)
for t in by_tid:
    by_tid[t].sort(key=lambda e: (e["_s"], -e["_e"]))

TARGET = "npu_fx_compiler inference"
lst = next((v for k, v in by_tid.items() if any(e["name"] == TARGET for e in v)), [])
steps = [e for e in lst if e["name"] == TARGET]
steps.sort(key=lambda e: e["_e"] - e["_s"])
if steps:
    n = len(steps)
    picks = [("中位短步", steps[n // 2]), ("长步(p90)", steps[int(n * 0.9)]), ("最长步", steps[-1])]
    for label, st in picks:
        dur = (st["_e"] - st["_s"]) / 1e3
        inner = [e for e in lst if e["_s"] >= st["_s"] and e["_e"] <= st["_e"] and e is not st]
        agg = collections.Counter()
        cnt = collections.Counter()
        for e in inner:
            agg[e["name"]] += e["_e"] - e["_s"]
            cnt[e["name"]] += 1
        print("\n  [%s] %.3f ms, 子事件 %d 个" % (label, dur, len(inner)))
        for name, d in agg.most_common(8):
            print("     %9.3f ms  %5d 次  %s" % (d / 1e3, cnt[name], str(name)[:70]))

print("\n== 3. args 抽样（看有没有 prefill/decode 标记或设备信息）==")
for name in ("npu_fx_compiler inference", "vllm::moe_forward_shared", "vllm::mla_forward",
             "aten::copy_", "aclnnMatmul"):
    for e in xs:
        if e["name"] == name:
            print("  %-28s args=%s" % (name[:28], json.dumps(e.get("args") or {}, ensure_ascii=False)[:300]))
            break

print("\n== 4. 事件时间戳类型 ==")
sample = [e for e in xs[:3]]
for e in sample:
    print("  ts=%r (%s)  dur=%r (%s)" % (e.get("ts"), type(e.get("ts")).__name__,
                                          e.get("dur"), type(e.get("dur")).__name__))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
