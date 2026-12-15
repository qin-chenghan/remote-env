#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $(basename "$DIR")"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：查 203 的 vllm 是否已含 host opt / compact_greedy / fastpath 补丁，以及 JIT 工具链"
  base64 -d > /tmp/probe_patches203.sh <<'B64EOF'
IyEvdXNyL2Jpbi9lbnYgYmFzaApzZXQgLXVvIHBpcGVmYWlsCkQ9ImRvY2tlciAtSCB1bml4Oi8v
L3Zhci9ydW4vZG9ja2VyLW9sZC5zb2NrIgpDVD1jb3JleDUtcHkzMTEKUz0vb3B0L2NvcmV4MzEx
L2xpYi9weXRob24zLjExL3NpdGUtcGFja2FnZXMvdmxsbQplY2hvICI9PT09PSAxLiB2bGxtIOa6
kOeggemHjOaYr+WQpuaciSBob3N0IG9wdCDooaXkuIEgPT09PT0iCiREIGV4ZWMgJENUIGJhc2gg
LWxjICJncmVwIC1ybCAnVkxMTV9IT1NUX09QVCcgJFMvIDI+L2Rldi9udWxsIHwgaGVhZCAtOCIK
ZWNobwplY2hvICI9PT09PSAyLiBjb21wYWN0X2dyZWVkeSDmlK/mjIEgPT09PT0iCiREIGV4ZWMg
JENUIGJhc2ggLWxjICJncmVwIC1ybiAnY29tcGFjdF9ncmVlZHknICRTL2NvbmZpZy8qLnB5ICRT
L2NvbmZpZy8qKi8qLnB5IDI+L2Rldi9udWxsIHwgaGVhZCAtNSIKZWNobwplY2hvICI9PT09PSAz
LiBUT1JDSF9NT0RVTEVfQVRUUl9GQVNUUEFUSCA9PT09PSIKJEQgZXhlYyAkQ1QgYmFzaCAtbGMg
ImdyZXAgLXJuICdUT1JDSF9NT0RVTEVfQVRUUl9GQVNUUEFUSCcgJFMvIDI+L2Rldi9udWxsIHwg
aGVhZCAtNSIKZWNobwplY2hvICI9PT09PSA0LiBzYW1wbGVfbG9naXRzX2N1ZGFncmFwaCA9PT09
PSIKJEQgZXhlYyAkQ1QgYmFzaCAtbGMgImdyZXAgLXJuICdzYW1wbGVfbG9naXRzX2N1ZGFncmFw
aCcgJFMvY29uZmlnLyoucHkgMj4vZGV2L251bGwgfCBoZWFkIC0zIgplY2hvCmVjaG8gIj09PT09
IDUuIOS4jiAzMiDnmoQgdmxsbSDmupDnoIHlt67lvILnur/ntKLvvIjmlofku7bmlbAv5aSn5bCP
77yJPT09PT0iCiREIGV4ZWMgJENUIGJhc2ggLWxjICJscyAtbGEgJFMvY29uZmlnLyB8IGhlYWQg
LTEwOyBlY2hvICctLSB2bGxtIOeJiOacrOaWh+S7tiAtLSc7IGNhdCAkUy92ZXJzaW9uLnB5IDI+
L2Rldi9udWxsIHwgaGVhZCAtMyB8fCAkRCBleGVjICRDVCBiYXNoIC1sYyAncHl0aG9uMyAtYyBc
ImltcG9ydCB2bGxtO3ByaW50KHZsbG0uX192ZXJzaW9uX18pXCInIgplY2hvCmVjaG8gIj09PT09
IDYuIOWuueWZqOWGhee8luivkeW3peWFt++8iHFra3YgSklUIOmcgOimge+8iT09PT09IgokRCBl
eGVjICRDVCBiYXNoIC1sYyAnd2hpY2ggY2xhbmcgY2xhbmcrKyBnY2MgZysrOyBjbGFuZyAtLXZl
cnNpb24gMj4vZGV2L251bGwgfCBoZWFkIC0xOyBweXRob24zIC1jICJpbXBvcnQgdG9yY2gudXRp
bHMuY3BwX2V4dGVuc2lvbiBhcyBlOyBwcmludChcImNwcF9leHRlbnNpb24gb2tcIikiIDI+JjEg
fCB0YWlsIC0xJwplY2hvCmVjaG8gIj09PT09IDcuIDMyIOS4iumCo+S4ieS7vea6kOeggeeahOS9
k+mHj++8iOWHhuWkhyBzY3DvvIk9PT09PSIKZWNobyAiKOi/meS4gOatpeWcqCAzMiDkuIrmiafo
oYzvvIzop4HkuIspIgo=
B64EOF
  bash /tmp/probe_patches203.sh
} 2>&1 | tee "$OUT"
printf '\n### exit: %s\n' "${PIPESTATUS[0]}" | tee -a "$OUT"
echo "结果已写入: $OUT"
