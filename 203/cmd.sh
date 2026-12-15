#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $(basename "$DIR")"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：查 transfer 下的 opt 包内容 + corex311-manifest"
  base64 -d > /tmp/probe_zips.sh <<'B64EOF'
IyEvdXNyL2Jpbi9lbnYgYmFzaApzZXQgLXVvIHBpcGVmYWlsCkQ9ImRvY2tlciAtSCB1bml4Oi8v
L3Zhci9ydW4vZG9ja2VyLW9sZC5zb2NrIgpDVD1jb3JleDUtcHkzMTEKZm9yIHogaW4gL2hvbWUv
cWNoL3RyYW5zZmVyLzIwM29wdC56aXAxIC9ob21lL3FjaC90cmFuc2Zlci9vcHQuemlwMTsgZG8K
ICBlY2hvICI9PT09PSAkeiA9PT09PSIKICAkRCBleGVjICRDVCBiYXNoIC1sYyAibHMgLWxoICck
eic7IGZpbGUgJyR6JzsgZWNobyAnLS0g5YmNIDMwIOadoeebriAtLSc7ICh1bnppcCAtbCAnJHon
IDI+L2Rldi9udWxsIHwgaGVhZCAtMzUpIHx8ICh0YXIgdHp2ZiAnJHonIDI+L2Rldi9udWxsIHwg
aGVhZCAtMzApIHx8IGVjaG8gJ+mDveS4jeaYryB6aXAvdGFyJyIKICBlY2hvCmRvbmUKZWNobyAi
PT09PT0gL29wdC9jb3JleDMxMS1tYW5pZmVzdCA9PT09PSIKJEQgZXhlYyAkQ1QgYmFzaCAtbGMg
J2xzIC1sYSAvb3B0L2NvcmV4MzExLW1hbmlmZXN0IHwgaGVhZCAtMTA7IGhlYWQgLTMwIC9vcHQv
Y29yZXgzMTEtbWFuaWZlc3QvKiAyPi9kZXYvbnVsbCB8IGhlYWQgLTQwJwo=
B64EOF
  bash /tmp/probe_zips.sh
} 2>&1 | tee "$OUT"
printf '\n### exit: %s\n' "${PIPESTATUS[0]}" | tee -a "$OUT"
echo "结果已写入: $OUT"
