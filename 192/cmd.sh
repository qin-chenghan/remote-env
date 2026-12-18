#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。修 build.json version 0.5.0-launch → 0.4.0-compat（与新版 lh_common 一致）；dry-run 验证。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 build.json version → 0.4.0-compat + dry-run"

  echo
  echo "===== 1. 修 build.json version ====="
  cp -a "$D/liblitehost.build.json" "$D/liblitehost.build.json.bak-$TS"
  python3 - <<PY
import json
p='$D/liblitehost.build.json'
b=json.load(open(p))
print('before:', b.get('version'), b.get('library_sha256')[:16])
b['version']='0.4.0-compat'
json.dump(b, open(p,'w'), indent=2)
print('after :', b.get('version'), b.get('library_sha256')[:16])
PY
  cat "$D/liblitehost.build.json"

  echo
  echo "===== 2. 校验一致性（lh_common VERSION vs build.json vs so sha） ====="
  python3 - <<PY
import json,hashlib
b=json.load(open('$D/liblitehost.build.json'))
import re
v=re.search(r"VERSION='([^']+)'", open('$D/lh_common.py').read()).group(1)
sha=hashlib.sha256(open('$D/liblitehost.so','rb').read()).hexdigest()
print('lh_common VERSION =', v)
print('build.json version =', b['version'], '| match:', v==b['version'])
print('so sha =', sha[:16], '| build sha =', b['library_sha256'][:16], '| match:', sha==b['library_sha256'])
PY

  echo
  echo "===== 3. dry-run（模型未就绪会报错，先看脚本检查） ====="
  docker exec corex5-py311 bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_base_tp2.sh" 2>&1 | tail -8

  echo
  echo "===== 4. 下载进度 ====="
  stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null
  pgrep -af dl_ms | grep -v pgrep | head -2 || echo "下载进程已结束"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
