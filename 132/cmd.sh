#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。检查 1017 safetensors 里专家权重/scale 的 tensor 名、dtype、shape。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

MODEL=/data/weights/DeepSeek-V4.1-Flash-1017

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 只读检查 1017 专家权重 safetensors 布局"
  echo

  timeout 120 docker exec cpu_moe bash -lc "python3 - <<'PY'
import json, struct
from pathlib import Path
root = Path('$MODEL')
idx = json.loads((root/'model.safetensors.index.json').read_text())
wmap = idx['weight_map']
names = sorted(k for k in wmap if 'experts' in k and 'shared' not in k)
print('total expert tensors:', len(names))
for n in names[:12]:
    print(' ', n, '->', wmap[n])
print('...')
for n in names[-8:]:
    print(' ', n, '->', wmap[n])
# read headers of shards containing first layer expert tensors
seen = {}
for n in names:
    if n.startswith('layers.0.ffn.experts.0.'):
        seen.setdefault(wmap[n], []).append(n)
for shard, ns in seen.items():
    p = root/shard
    with open(p,'rb') as f:
        hlen = struct.unpack('<Q', f.read(8))[0]
        hdr = json.loads(f.read(hlen))
    print('shard', shard, 'size', p.stat().st_size, 'tensors', len(hdr)-1)
    for n in sorted(ns):
        meta = hdr[n]
        print('  ', n, meta['dtype'], meta['shape'], meta['data_offsets'])
PY"
  echo

  echo "### 完成：专家权重布局检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
