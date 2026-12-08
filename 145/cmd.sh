#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。对 145 上的大 torch trace 做结构化体检，只回传统计结果。
#   trace_view.json = Chrome trace 事件数组（或 {traceEvents:[...]}）。
#   输出：文件信息、事件类别/阶段分布、kernel TopN（按累计时长）、
#         流/线程分布、时间跨度、CPU 侧 launch 与 device kernel 的对比。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TRACE=/home/qch/docs/trace/trace_view.json

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "== 文件 =="
  ls -la "$TRACE" 2>&1
  df -h /home | tail -1
  echo
  echo "== python =="
  python3 -V

  python3 - "$TRACE" <<'PY'
import collections
import json
import os
import sys

path = sys.argv[1]
size = os.path.getsize(path)
print("file_bytes %d (%.2f GiB)" % (size, size / 2**30))

with open(path, "rb") as f:
    head = f.read(64).lstrip()
with open(path, "rb") as f:
    tail = f.read()[-64:].strip()
print("head %r" % head[:40])
print("tail %r" % tail[-40:])

with open(path, "r") as f:
    data = json.load(f)
ev = data["traceEvents"] if isinstance(data, dict) else data
print("events %d" % len(ev))

cats = collections.Counter()
phs = collections.Counter()
names = collections.Counter()
for e in ev:
    cats[e.get("cat")] += 1
    phs[e.get("ph")] += 1
    names[e.get("name")] += 1

print("\n== ph 分布 ==")
for k, v in phs.most_common():
    print("  %-10s %d" % (k, v))
print("\n== cat 分布 (top 20) ==")
for k, v in cats.most_common(20):
    print("  %-24s %d" % (k, v))

# durations
dur = [e for e in ev if e.get("ph") == "X" and "dur" in e]
ts = [e["ts"] for e in dur if "ts" in e]
if ts:
    print("\nspan %.3f s (ts min..max)" % ((max(ts) - min(ts)) / 1e6))

flows = [e for e in ev if e.get("ph") == "s" or e.get("ph") == "f"]
print("flow_start/end events %d" % len(flows))

# kernels: cat kernel or name looks like kernel; args.device present
kern = [e for e in dur if e.get("cat") == "kernel"]
print("\n== kernel 事件 %d ==" % len(kern))
if kern:
    by_name = collections.defaultdict(lambda: [0, 0.0])
    for e in kern:
        r = by_name[e.get("name")]
        r[0] += 1
        r[1] += e.get("dur", 0.0)
    total = sum(v[1] for v in by_name.values())
    print("kernel 累计 %.3f s" % (total / 1e6))
    print("\n== kernel Top30（累计时长）==")
    for name, (cnt, d) in sorted(by_name.items(), key=lambda x: -x[1][1])[:30]:
        print("  %8.3f s  %5.1f%%  %7d 次  avg %8.1f us  %s"
              % (d / 1e6, 100 * d / total if total else 0, cnt, d / cnt, name[:90]))

    dev = collections.Counter((e.get("args") or {}).get("device") for e in kern)
    print("\n== kernel device 分布 ==")
    for k, v in dev.most_common():
        print("  %s %d" % (k, v))
    st = collections.Counter((e.get("args") or {}).get("stream") for e in kern)
    print("== kernel stream 分布 ==")
    for k, v in st.most_common(10):
        print("  %s %d" % (k, v))

print("\n== 名称 Top40（全部事件）==")
for k, v in names.most_common(40):
    print("  %7d  %s" % (v, str(k)[:90]))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
