#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。分析 145 上的 torch trace_view.json（纯 CPU 侧 trace）：
#   1) 元数据：process/thread 名称，确认 runtime
#   2) CPU 算子自耗时（含子算子扣除）Top30 + 计数 Top30
#   3) 各线程的时间构成：忙 / 空闲，最长空档
#   4) async_task_queue / enqueue / dequeue 的排队延迟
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
  ls -la "$TRACE" 2>&1

  python3 - "$TRACE" <<'PY'
import collections
import json
import sys

path = sys.argv[1]
with open(path) as f:
    ev = json.load(f)
if isinstance(ev, dict):
    ev = ev["traceEvents"]


def num(x, d=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return d


# ---- 1. 元数据 ----
print("\n== 元数据 (ph=M) ==")
for e in ev:
    if e.get("ph") == "M":
        a = e.get("args") or {}
        print("  %s tid=%s name=%s args=%s" % (e.get("name"), e.get("tid"), e.get("cat"),
                                               {k: v for k, v in a.items() if k != "External id"}))

# ---- 2. X 事件，按 tid 建树算自耗时 ----
xs = [e for e in ev if e.get("ph") == "X" and "dur" in e]
print("\nX events %d" % len(xs))
tids = collections.Counter(e.get("tid") for e in xs)
print("tid 分布: %s" % tids.most_common(10))

self_us = collections.defaultdict(float)
incl_us = collections.defaultdict(float)
cnt = collections.Counter()
by_tid = collections.defaultdict(list)

for e in xs:
    s, d = num(e.get("ts")), num(e.get("dur"))
    n = e.get("name")
    cnt[n] += 1
    incl_us[n] += d
    by_tid[e.get("tid")].append((s, s + d, n))

for tid, lst in by_tid.items():
    lst.sort()
    stack = []
    for s, e_, n in lst:
        while stack and stack[-1][1] <= s:
            stack.pop()
        cov = 0.0
        for cs, ce, _ in stack:
            cov += max(0.0, min(ce, e_) - max(cs, s))
        self_us[n] += max(0.0, (e_ - s) - cov)
        stack.append((s, e_, n))

total_incl = sum(incl_us.values())
print("\n== 自耗时 Top30 ==")
print("  %-10s %-10s %-9s %-9s  %s" % ("self_s", "share", "count", "avg_us", "name"))
for name, d in sorted(self_us.items(), key=lambda x: -x[1])[:30]:
    c = cnt[name]
    print("  %10.3f %9.1f%% %9d %9.1f  %s" % (d / 1e6, 100 * d / total_incl if total_incl else 0,
                                              c, d / c, str(name)[:100]))

print("\n== 计数 Top30 ==")
for name, c in cnt.most_common(30):
    print("  %8d  avg %9.1f us  total %8.3f s  %s"
          % (c, incl_us[name] / c, incl_us[name] / 1e6, str(name)[:90]))

# ---- 3. 每线程时间构成 ----
print("\n== 每线程（主线程附近）忙/闲 ==")
for tid, lst in sorted(by_tid.items(), key=lambda x: -len(x[1]))[:6]:
    span = lst[-1][1] - lst[0][0]
    busy = 0.0
    cur = None
    cs = ce = 0.0
    for s, e_, _ in lst:
        if cur is None:
            cs, ce = s, e_
            cur = 1
        elif s <= ce:
            ce = max(ce, e_)
        else:
            busy += ce - cs
            cs, ce = s, e_
    if cur:
        busy += ce - cs
    print("  tid=%s events=%d span %.2fs busy %.2fs (%.1f%%)"
          % (tid, len(lst), span / 1e6, busy / 1e6, 100 * busy / span if span else 0))

# ---- 4. 全局空档 ----
allx = sorted((num(e.get("ts")), num(e.get("ts")) + num(e.get("dur")))
              for e in xs if e.get("tid") == 1) or \
       sorted((num(e.get("ts")), num(e.get("ts")) + num(e.get("dur"))) for e in xs)
if allx:
    gaps = []
    cur_end = allx[0][1]
    for s, e_ in allx[1:]:
        if s > cur_end:
            gaps.append(s - cur_end)
        cur_end = max(cur_end, e_)
    gaps.sort(reverse=True)
    print("\n== 同线程空档 ==")
    print("  总空档 %.3f s（%d 段）；最大 5 段: %s us"
          % (sum(gaps) / 1e6, len(gaps), ["%.1f" % g for g in gaps[:5]]))

# ---- 5. enqueue/dequeue 排队 ----
print("\n== flow (s/f) 与 async 队列 ==")
async_ev = [e for e in ev if e.get("cat") in ("async_task_queue", "enqueue", "dequeue")]
print("  async 相关事件 %d" % len(async_ev))
byname = collections.Counter(e.get("name") for e in async_ev)
for k, v in byname.most_common(12):
    print("    %7d %s" % (v, str(k)[:90]))
PY
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
