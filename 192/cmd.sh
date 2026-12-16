#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。同步 build.json 的 library_sha256 到 x86 so 的 sha256 → 重跑单 case 冒烟。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
CT=corex5-py311
L=$D/smoke_base.log
CASES=$D/cases_smoke.txt
EXPECT_SHA=1f7fbcbca53a5faba99062b85dbcf5360ace0e256133204e8355c344b159d38d

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：同步 build.json library_sha256 → 重跑冒烟"

  echo
  echo "===== 1. 当前 so sha256 与预期（203 x86 的）====="
  sha256sum "$D/liblitehost.so" "$D/liblitehost.build.json"
  echo "期望(203 x86): $EXPECT_SHA"

  echo
  echo "===== 2. 更新 build.json 的 library_sha256（只改这一字段）====="
  python3 - "$D/liblitehost.build.json" <<'PY'
import json,sys,hashlib
p=sys.argv[1]
b=json.load(open(p))
so=open(p.rsplit('/',1)[0]+'/liblitehost.so','rb').read()
h=hashlib.sha256(so).hexdigest()
print("old:",b.get("library_sha256"))
b["library_sha256"]=h
json.dump(b,open(p,'w'),indent=2)
print("new:",h)
PY
cat "$D/liblitehost.build.json" | head -6

  echo
  echo "===== 3. 清掉失败的上一次冒烟产物 ====="
  ls -d "$D"/vllmBench/smoke-base_* 2>/dev/null
  rm -rf "$D"/vllmBench/smoke-base_* 2>/dev/null || true

  echo
  echo "===== 4. 重跑单 case 冒烟 ====="
  echo "128 128" > "$CASES"
  TID="smoke-base_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TID"
  : > "$L"
  docker exec -d "$CT" bash -lc "cd $D && TEST_ID=$TID CASES_FILE=$CASES CASE_INTERVAL=10 bash ./vllmBench_lite_base.sh > $L 2>&1"
  sleep 15
  echo "-- 容器内进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server|vllm' | head -6"
  echo "-- 日志 --"
  tail -20 "$L" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
