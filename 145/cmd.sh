#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。拆解 aten::copy_：按子事件分类为设备拷贝 / 纯 CPU 拷贝，
#       并统计它们出现在哪个父调用下。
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

by_tid = collections.defaultdict(list)
for e in xs:
    by_tid[e.get("tid")].append(e)
for t in by_tid:
    by_tid[t].sort(key=lambda e: (e["_s"], -e["_e"]))

COPIES = [e for e in xs if e["name"] == "aten::copy_"]
print("aten::copy_ 总数 %d，累计 %.3f s，平均 %.1f us"
      % (len(COPIES), sum(e["_e"] - e["_s"] for e in COPIES) / 1e6,
         sum(e["_e"] - e["_s"] for e in COPIES) / len(COPIES)))

# ---- 1. 按直接子事件分类 ----
cls = collections.defaultdict(lambda: [0, 0.0])
for e in COPIES:
    lst = by_tid[e["tid"]]
    kinds = set()
    for c in lst:
        if c is e:
            continue
        if c["_s"] >= e["_s"] and c["_e"] <= e["_e"]:
            n = c["name"]
            if "host_to_device" in n:
                kinds.add("设备拷贝 H2D")
            elif "device_to_host" in n:
                kinds.add("设备拷贝 D2H")
            elif "device_to_device" in n:
                kinds.add("设备拷贝 D2D")
            elif n.startswith("aclnn") or n.startswith("aclnnInplace"):
                kinds.add("设备算子 " + n)
    key = " + ".join(sorted(kinds)) if kinds else "纯 CPU 拷贝（无子事件）"
    cls[key][0] += 1
    cls[key][1] += e["_e"] - e["_s"]

print("\n== 按子事件分类 ==")
for k, (c, d) in sorted(cls.items(), key=lambda x: -x[1][1]):
    print("  %7d 次  合计 %8.3f s  平均 %7.1f us  %s" % (c, d / 1e6, d / c, k))

# ---- 2. 父调用归属（最近的外层非 copy 事件）----
print("\n== 出现在哪个父调用下（取最近外层）==")
parent = collections.defaultdict(lambda: [0, 0.0])
for e in COPIES:
    lst = by_tid[e["tid"]]
    # 找完全包住它的最小事件
    best = None
    for c in lst:
        if c is e:
            continue
        if c["_s"] <= e["_s"] and c["_e"] >= e["_e"]:
            if best is None or (c["_e"] - c["_s"]) < (best["_e"] - best["_s"]):
                best = c
    key = best["name"] if best else "(顶层)"
    parent[key][0] += 1
    parent[key][1] += e["_e"] - e["_s"]
for k, (c, d) in sorted(parent.items(), key=lambda x: -x[1][1])[:12]:
    print("  %7d 次  合计 %8.3f s  %s" % (c, d / 1e6, str(k)[:70]))

# ---- 3. 时长分布 + 样例 args ----
durs = sorted((e["_e"] - e["_s"]) / 1e3 for e in COPIES)
print("\n== 时长分位（us）==")
for p in (0, 10, 50, 90, 99, 100):
    print("  p%-3d %10.2f" % (p, durs[min(int(len(durs) * p / 100), len(durs) - 1)]))
print("\n样例 args:")
for e in COPIES[:3]:
    print("  dur=%.1fus args=%s" % ((e["_e"] - e["_s"]) / 1e3,
                                    json.dumps(e.get("args") or {}, ensure_ascii=False)[:300]))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
