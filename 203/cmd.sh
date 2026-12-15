#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $(basename "$DIR")"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：确认容器内 vllm 进程归属 + 我的 base 是否完成"
  base64 -d > /tmp/check203.sh <<'B64EOF'
IyEvdXNyL2Jpbi9lbnYgYmFzaApzZXQgLXVvIHBpcGVmYWlsCkQ9ImRvY2tlciAtSCB1bml4Oi8v
L3Zhci9ydW4vZG9ja2VyLW9sZC5zb2NrIgpDVD1jb3JleDUtcHkzMTEKZWNobyAiPT09PT0gMS4g
5oiR6Ieq5bex55qEIGJhc2Ug6YeH6ZuG54q25oCBID09PT09IgplY2hvICItLSDlkK/liqjml6Xl
v5cgLS0iCnRhaWwgLTYgL2hvbWUvcWNoL3NjcmlwdHMvbGl0ZWhvc3RfcGVyZi8xMjE1LWZpbmFs
LWJhc2UtbGF1bmNoLmxvZyAyPi9kZXYvbnVsbCB8fCBlY2hvICIo5pegKSIKZWNobyAiLS0g5pWw
5o2u55uu5b2VIC0tIgpmb3IgZCBpbiAvaG9tZS9xY2gvc2NyaXB0cy9saXRlaG9zdF9wZXJmL3Zs
bG1CZW5jaC1maW5hbC8qLzsgZG8KICBbIC1kICIkZCIgXSB8fCBjb250aW51ZQogIGVjaG8gIiAg
JChiYXNlbmFtZSAiJGQiKToganNvbj0kKGxzICIkZCIvYnM4XyouanNvbiAyPi9kZXYvbnVsbCB8
IHdjIC1sKSBIPSQoWyAtZiAiJGQvaG9zdF9zdW1tYXJ5L3JlcG9ydC50eHQiIF0gJiYgZWNobyBP
SyB8fCBlY2hvIE5PKSBzaXplPSQoZHUgLXNoICIkZCIgMj4vZGV2L251bGwgfCBjdXQgLWYxKSIK
ZG9uZQplY2hvICItLSDmiJHnmoTov5vnqIvov5jlnKjlkJcgLS0iCnBncmVwIC1hZiAndmxsbUJl
bmNoX2xpdGVfZmluYWxfYmFzZS5zaCcgfCBncmVwIC12IHBncmVwIHwgaGVhZCAtMiB8fCBlY2hv
ICIgIOW3sue7k+adnyIKCmVjaG8KZWNobyAiPT09PT0gMi4g5a655Zmo5YaF5omA5pyJIHZsbG0g
6L+b56iLID09PT09IgokRCBleGVjICRDVCBiYXNoIC1sYyAncHMgLWVmIHwgZ3JlcCAtRSAidmxs
bXxhcGlfc2VydmVyIiB8IGdyZXAgLXYgZ3JlcCB8IGhlYWQgLTEwJyAyPiYxCgplY2hvCmVjaG8g
Ij09PT09IDMuIOi/m+eoi+WxnuS4u+S4juWQr+WKqOaXtumXtCA9PT09PSIKJEQgZXhlYyAkQ1Qg
YmFzaCAtbGMgJ3BzIC1lbyBwaWQscHBpZCx1c2VyLGxzdGFydCxhcmdzIHwgZ3JlcCAtRSAiYXBp
X3NlcnZlcnx2bGxtIiB8IGdyZXAgLXYgZ3JlcCB8IGhlYWQgLTYnIDI+JjEKCmVjaG8KZWNobyAi
PT09PT0gNC4g56uv5Y+j5Y2g55SoID09PT09IgokRCBleGVjICRDVCBiYXNoIC1sYyAnc3MgLWx0
bnAgMj4vZGV2L251bGwgfCBncmVwIC1FICI6ODg0WzAtOV0iIHx8IGVjaG8gIiAg5pegIDg4NHgg
56uv5Y+jIicgMj4mMQoKZWNobwplY2hvICI9PT09PSA1LiBHUFUg5pi+5a2YID09PT09IgokRCBl
eGVjICRDVCBiYXNoIC1sYyAnaXhzbWkgLS1xdWVyeS1ncHU9bWVtb3J5LnVzZWQsbWVtb3J5LmZy
ZWUgLS1mb3JtYXQ9Y3N2LG5vaGVhZGVyIDI+JjEgfCBoZWFkIC00JyAyPiYxCgplY2hvCmVjaG8g
Ij09PT09IDYuIOWFtuS7lueUqOaIt+eahOmHh+mbhuebruW9leaYr+WQpuacieaWsOaVsOaNriA9
PT09PSIKbHMgLWxhdCAtLXRpbWUtc3R5bGU9KyVtLSVkXyVIOiVNIC9ob21lL3owMDk5MjY1MS92
bGxtQmVuY2gvIDI+L2Rldi9udWxsIHwgaGVhZCAtNgo=
B64EOF
  bash /tmp/check203.sh
} 2>&1 | tee "$OUT"
printf '\n### exit: %s\n' "${PIPESTATUS[0]}" | tee -a "$OUT"
echo "结果已写入: $OUT"
