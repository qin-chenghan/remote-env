#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入** + 只读等待。等 235 8B 下载完成（按 DONE 标记，最多等 40 分钟），
#       校验模型，然后部署 TP2 脚本与 ranks 版 toolkit 到 /home/qch/scripts/litehost_perf/
#       并做 bash -n + HOST_DRY_RUN=1 干跑（不启动服务）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DST=/home/models/qwen3-8b-w8a8
TOTAL=9438580672
TP2="$DIR/payload/tp2"
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 等待 235 8B 下载完成 + 校验 + 部署 TP2"
  echo

  echo "===== 1. 等下载完成（按 DONE 标记，最多 2400s，每 30s）====="
  ok=0
  for i in $(seq 1 80); do
    if [ -f "$DST/model.safetensors" ] && [ "$(stat -c%s "$DST/model.safetensors" 2>/dev/null)" = "$TOTAL" ]; then ok=1; break; fi
    if grep -q 'SIZE MISMATCH\|FAIL' "$DST/dl_chunks.log" 2>/dev/null; then echo "下载失败标记："; tail -5 "$DST/dl_chunks.log"; break; fi
    # 仍在下？
    if ! pgrep -f 'dl_8b_chunks' >/dev/null 2>&1; then
      sleep 3
      if [ -f "$DST/model.safetensors" ] && [ "$(stat -c%s "$DST/model.safetensors" 2>/dev/null)" = "$TOTAL" ]; then ok=1; fi
      break
    fi
    if [ $((i % 4)) -eq 1 ]; then echo "[$(date '+%T')] 等待中 i=$i size=$(du -sh $DST/parts 2>/dev/null | cut -f1) 进程=$(pgrep -fc dl_8b_chunks || echo 0)"; fi
    sleep 30
  done
  echo "-- dl_chunks.log tail --"; tail -8 "$DST/dl_chunks.log" 2>/dev/null
  echo "-- model.safetensors --"; ls -l "$DST/model.safetensors" 2>/dev/null || echo "未就绪"
  echo "-- 目录 --"; ls -la "$DST" 2>/dev/null | head -20
  echo "ok=$ok"

  if [ "$ok" != 1 ]; then
    echo "===== 下载未完成，跳过部署 ====="
    echo "### 完成（等待超时或未完成）"
    exit 0
  fi

  echo
  echo "===== 2. 模型校验 ====="
  echo "size=$(stat -c%s $DST/model.safetensors)"
  head -c 8 "$DST/model.safetensors" | od -An -c | head -1
  python3 -c "
import json
c=json.load(open('$DST/config.json'))
print('arch=',c.get('architectures'),'layers=',c.get('num_hidden_layers'),'quant=',c.get('quantization_config',{}).get('quant_method'))
" 2>&1 | head -3

  echo
  echo "===== 3. 部署 TP2 脚本 + ranks 版 toolkit 到 $P ====="
  ls -la $TP2 2>/dev/null || { echo "ERROR: 找不到 payload/tp2"; exit 2; }
  cp -f $TP2/lh_common.py $TP2/lhctl.py $TP2/analyze_litehost.py $TP2/bench_driver.py $P/
  cp -f $TP2/vllmBench_lite_base_tp2.sh $TP2/vllmBench_lite_opt_tp2.sh $P/
  chmod +x $P/vllmBench_lite_base_tp2.sh $P/vllmBench_lite_opt_tp2.sh
  echo "-- 文件 --"
  ls -la $P/lh_common.py $P/lhctl.py $P/analyze_litehost.py $P/bench_driver.py $P/vllmBench_lite_*tp2.sh
  echo "-- 语法检查（容器内）--"
  docker exec corex5-v0.23.0 bash -lc "bash -n $P/vllmBench_lite_base_tp2.sh && bash -n $P/vllmBench_lite_opt_tp2.sh && echo 'syntax OK' && python3 -c 'import sys; sys.path.insert(0,\"$P\"); import lh_common; print(\"toolkit VERSION=\",lh_common.VERSION)'" 2>&1 | tail -5
  echo "-- liblitehost 校验 --"
  docker exec corex5-v0.23.0 bash -lc "cd $P && python3 -c \"
import json,hashlib
b=json.load(open('liblitehost.build.json'))
h=hashlib.sha256(open('liblitehost.so','rb').read()).hexdigest()
print('build version',b['version'],'sha match',h==b['library_sha256'])
\"" 2>&1 | tail -3

  echo
  echo "===== 4. HOST_DRY_RUN 干跑（不启动服务）====="
  docker exec corex5-v0.23.0 bash -lc "cd $P && TEST_ID=dryrun_tp2 HOST_DRY_RUN=1 bash vllmBench_lite_base_tp2.sh" 2>&1 | tail -12
  echo "-- opt 干跑 --"
  docker exec corex5-v0.23.0 bash -lc "cd $P && TEST_ID=dryrun_tp2_opt HOST_DRY_RUN=1 bash vllmBench_lite_opt_tp2.sh" 2>&1 | tail -12
  echo
  echo "### 完成：235 TP2 部署 + 干跑"
} 2>&1 | tee "$OUT"
