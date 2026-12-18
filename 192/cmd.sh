#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。验证模型文件完整性 + 降频到 2.9GHz（绑核 64-127）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：验证模型 + 降频 2.9GHz"

  echo
  echo "===== 1. 模型文件 ====="
  ls -la "$MODEL" 2>/dev/null
  du -sh "$MODEL" 2>/dev/null
  echo "--- config.json ---"
  python3 -c "
import json
c=json.load(open('$MODEL/config.json'))
print('arch', c.get('architectures'), 'type', c.get('model_type'), 'layers', c.get('num_hidden_layers'), 'hidden', c.get('hidden_size'))
q=c.get('quantization_config') or {}
print('quant_method', q.get('quant_method'), 'format', q.get('format'))
print('ignore', q.get('ignore'))
cg=(q.get('config_groups') or {}).get('group_0') or {}
print('acts', (cg.get('input_activations') or {}).get('type'), 'dyn', (cg.get('input_activations') or {}).get('dynamic'), '| weights', (cg.get('weights') or {}).get('type'), (cg.get('weights') or {}).get('strategy'))
" 2>&1
  echo "--- safetensors index ---"
  ls -la "$MODEL/model.safetensors.index.json" 2>/dev/null || echo "(无 index，单文件 9.4G 正常)"
  df -h /home | tail -1

  echo
  echo "===== 2. 降频到 2.9GHz（绑核 64-127） ====="
  bash "$DIR/set_cpu_freq.sh" 2900000 2>&1

  echo
  echo "===== 3. 降频后状态 ====="
  echo "--- /proc/cpuinfo 抽样 ---"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | head -4
  echo "--- GPU / 端口 ---"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server|bench serve|dl_ms|dl_chunks' | grep -v pgrep | head -4 || echo "无残留进程"
  echo "--- ACS 现状（是否仍需改 grub） ---"
  for d in 82:00.0 e2:00.0; do lspci -vvv -s $d 2>/dev/null | grep -i "ACSCtl" | head -1; done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
