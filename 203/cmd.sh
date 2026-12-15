#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮写入：投放独立启动脚本 start_base_1215.sh，执行后立即返回。"

  T=/home/qch/scripts/litehost_perf/start_base_1215.sh
  base64 -d > "$T" <<'B64EOF'
IyEvdXNyL2Jpbi9lbnYgYmFzaApzZXQgLXVvIHBpcGVmYWlsCkQ9ImRvY2tlciAtSCB1bml4Oi8v
L3Zhci9ydW4vZG9ja2VyLW9sZC5zb2NrIgpTPS9ob21lL3FjaC9zY3JpcHRzL2xpdGVob3N0X3Bl
cmYKTE9HPSIkUy8xMjE1LWZpbmFsLWJhc2UtbGF1bmNoLmxvZyIKCmVjaG8gIj09PSDpooTmo4Ag
JChkYXRlICcrJUYgJVQnKSA9PT0iCiREIGV4ZWMgY29yZXg1LXB5MzExIGJhc2ggLWxjICdzcyAt
bHRuIDI+L2Rldi9udWxsIHwgZ3JlcCAtcSAiOjg4NDggIiAmJiBlY2hvICI4ODQ4PeWNoOeUqCIg
fHwgZWNobyAiODg0OD3nqbrpl7IiJyAyPiYxIHwgdGFpbCAtMQokRCBleGVjIGNvcmV4NS1weTMx
MSBiYXNoIC1sYyAnaXhzbWkgLS1xdWVyeS1ncHU9bWVtb3J5LmZyZWUgLS1mb3JtYXQ9Y3N2LG5v
aGVhZGVyLG5vdW5pdHMgMj4mMSB8IGhlYWQgLTQnIDI+JjEgfCB0ciAnXG4nICcgJzsgZWNobwpk
ZiAtaCAvaG9tZSB8IGF3ayAnTlI9PTJ7cHJpbnQgIi9ob21lIOWPr+eUqCAiJDR9JwoKaWYgcGdy
ZXAgLWYgJ3ZsbG1CZW5jaF9saXRlX2ZpbmFsX2Jhc2Uuc2gnID4vZGV2L251bGwgMj4mMTsgdGhl
bgogIGVjaG8gIuW3suaciSBiYXNlIOmHh+mbhuWcqOi3ke+8jOS4jemHjeWkjeWQr+WKqCIKICBl
eGl0IDAKZmkKCmVjaG8gIj09PSDlkK/liqggJChkYXRlICcrJUYgJVQnKSA9PT0iCnNldHNpZCBu
b2h1cCAkRCBleGVjIGNvcmV4NS1weTMxMSBiYXNoIC1sYyAiYmFzaCAkUy92bGxtQmVuY2hfbGl0
ZV9maW5hbF9iYXNlLnNoIiBcCiAgPiAiJExPRyIgMj4mMSA8IC9kZXYvbnVsbCAmCmVjaG8gImRl
dGFjaGVkIHBpZD0kISIKc2xlZXAgOAplY2hvICI9PT0gOHMg5ZCOID09PSIKdGFpbCAtNCAiJExP
RyIgMj4vZGV2L251bGwKZWNobyAtbiAi6L+b56iLOiAiOyBwZ3JlcCAtZiAndmxsbUJlbmNoX2xp
dGVfZmluYWxfYmFzZS5zaCcgPi9kZXYvbnVsbCAyPiYxICYmIGVjaG8gUlVOTklORyB8fCBlY2hv
IOacqui1two=
B64EOF
  chmod +x "$T"
  ls -l "$T"
  bash -n "$T" && echo "语法OK"

  echo
  echo "===== 执行（8 秒内返回）====="
  bash "$T"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
