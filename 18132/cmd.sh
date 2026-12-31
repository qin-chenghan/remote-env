#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只改 /home/qch/env/set_proxy.sh）**。修 no_proxy 通配符写法：
#   Python urllib/aiohttp 只认精确匹配/后缀匹配，`127.0.0.*` / `*.local` 等通配符不生效
#   → 本机 127.0.0.1 请求被误走代理。改成精确 IP + 后缀形式，并备份原文件、Python 验证。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

SP=/home/qch/env/set_proxy.sh

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 set_proxy.sh 的 no_proxy（去通配符）"
  echo

  echo "===== 0. 现状（只打印 no_proxy 相关行）====="
  grep -n 'no_proxy\|NO_PROXY' "$SP" 2>/dev/null | head -10
  echo "-- 本机 IP --"
  hostname -I 2>/dev/null
  echo

  echo "===== 1. 备份 ====="
  cp -p "$SP" "$SP.bak-$TS" && echo "backup: $SP.bak-$TS"
  echo

  echo "===== 2. 生成新 no_proxy（精确 IP + 后缀，无通配符）====="
  # 取本机所有 IPv4 地址
  MYIPS=$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+\.' | tr '\n' ',' )
  # 通配符形式（curl 认）与精确/后缀形式（Python 认）都保留
  NEWNP="localhost,127.0.0.1,127.0.0.2,::1,${MYIPS}127.0.0.*,10.*,192.168.*,*.local,.local,*.huawei.com,.huawei.com,*.athuawei.com,.athuawei.com"
  NEWNP="${NEWNP//,,/,}"
  echo "new no_proxy: $NEWNP"
  # 只替换 export no_proxy= 那一行（保持其余内容不变）
  python3 - "$SP" "$NEWNP" <<'PY'
import sys, re
p, newnp = sys.argv[1], sys.argv[2]
s = open(p).read()
lines = s.splitlines(keepends=True)
out = []
changed = False
for ln in lines:
    if re.match(r'\s*export\s+no_proxy=', ln):
        out.append(f'export no_proxy="{newnp}"\n'); changed = True
    elif re.match(r'\s*no_proxy=', ln):
        out.append(f'no_proxy="{newnp}"\n'); changed = True
    else:
        out.append(ln)
if not changed:
    out.append(f'export no_proxy="{newnp}"\n')
open(p, 'w').write(''.join(out))
print("patched lines:", sum(1 for l in out if 'no_proxy=' in l))
PY
  echo "-- 改后 no_proxy 行 --"
  grep -n 'no_proxy' "$SP" | head -10
  echo

  echo "===== 3. Python 验证（模拟 source 后）====="
  ( source "$SP" >/dev/null 2>&1 || true
    /home/qch/venv-vllm/bin/python - <<'PY'
import os, urllib.request
print("no_proxy=", os.environ.get("no_proxy"))
for h in ["127.0.0.1", "localhost", "foo.local", "a.huawei.com", "example.com"]:
    print(f"  proxy_bypass({h!r}) = {urllib.request.proxy_bypass(h)}")
PY
  )
  echo

  echo "===== 4. curl 验证（source 后 --noproxy 不传，应能访问 127.0.0.1）====="
  ( source "$SP" >/dev/null 2>&1 || true
    echo "curl http://127.0.0.1:1 (期望连接被拒 = 没走代理):"
    curl -s --max-time 3 -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:1/" 2>&1 | tail -1
  )
  echo

  echo "===== 5. 当前 qwen maxbs 进程 ====="
  pgrep -af 'qwen_maxbs_128|vllm.entrypoints' | grep -v pgrep | head -4 || echo "(无)"
  tail -3 /home/qch/qwen_maxbs/run.log 2>/dev/null

  echo
  echo "### 完成：set_proxy.sh no_proxy 修复"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
