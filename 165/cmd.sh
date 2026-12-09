#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。分析已采集的窗口数据，看每步处理的 token 数分布：
#   1) scheduled_tokens 的分布（prefill 步 vs decode 步各多少）；
#   2) 按 token 数归一后的 H（H ÷ tokens）；
#   3) 逐步的 wall/S 与 token 数的关系。
#   用来判断"每步 H"是否和 32 同口径。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 分析窗口数据的 token 分布（只读）"

  echo
  echo "== 最近的窗口文件 =="
  docker exec "$CT" bash -lc 'ls -lt /home/qch/litehost_npu_*.jsonl 2>/dev/null | head -3' 2>&1

  echo
  echo "== 按 token 数分布 =="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, glob, collections, statistics
files = sorted(glob.glob('/home/qch/litehost_npu_*.jsonl'), key=lambda p: __import__('os').path.getmtime(p))
if not files:
    print('无数据'); raise SystemExit
p = files[-1]; print('文件:', p)
rows=[json.loads(l) for l in open(p) if l.strip()]
r0=[r for r in rows if r['rank']==0]
print('rank0 步数:', len(r0))

# token 数分布
dist = collections.Counter(r['scheduled_tokens'] for r in r0)
print('scheduled_tokens 分布（前 12 个最常见值）:')
for tok, cnt in dist.most_common(12):
    sub=[r for r in r0 if r['scheduled_tokens']==tok]
    h=statistics.mean((r['wall_ns']-r['sync_ns']) for r in sub)/1e6
    s=statistics.mean(r['sync_ns'] for r in sub)/1e6
    w=statistics.mean(r['wall_ns'] for r in sub)/1e6
    print(f'  tokens={tok:5d} 步数={cnt:5d} wall={w:8.3f}ms S={s:8.3f}ms H={h:8.3f}ms H/token={h/tok:8.4f}ms')

# 总归一
tot_tok=sum(r['scheduled_tokens'] for r in r0)
tot_h=sum(r['wall_ns']-r['sync_ns'] for r in r0)/1e9
tot_s=sum(r['sync_ns'] for r in r0)/1e9
print()
print(f'合计: 步数={len(r0)} tokens={tot_tok} H={tot_h:.3f}s S={tot_s:.3f}s')
print(f'每 token H={tot_h/tot_tok*1e3:.4f}ms 每 token S={tot_s/tot_tok*1e3:.4f}ms')

# 区分 prefill / decode
pf=[r for r in r0 if r['scheduled_tokens']>1]
dc=[r for r in r0 if r['scheduled_tokens']==1]
for name, sub in (('prefill(>1)', pf), ('decode(=1)', dc)):
    if not sub: continue
    tk=sum(r['scheduled_tokens'] for r in sub)
    h=sum(r['wall_ns']-r['sync_ns'] for r in sub)/1e9
    s=sum(r['sync_ns'] for r in sub)/1e9
    print(f'{name}: 步数={len(sub)} tokens={tk} H={h:.3f}s S={s:.3f}s '
          f'每步H={h/len(sub)*1e3:.3f}ms 每k-tokenH={h/tk*1e6:.3f}ms')
PY" 2>&1 | head -30

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
