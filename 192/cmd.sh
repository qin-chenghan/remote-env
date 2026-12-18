#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 出网能力：代理可达哪些站点；184/203 是否有外网/可达。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：出网能力测试"

  echo
  echo "===== 1. 宿主走代理访问各站点 ====="
  source /home/qch/env/set_proxy.sh 2>/dev/null
  echo "proxy=$http_proxy"
  for u in https://pypi.tuna.tsinghua.edu.cn/simple/ https://github.com https://modelscope.cn https://hf-mirror.com https://huggingface.co https://www.modelscope.cn; do
    code=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$u" 2>&1)
    echo "$u -> $code"
  done

  echo
  echo "===== 2. 宿主直连（无代理） ====="
  for u in https://modelscope.cn https://hf-mirror.com https://pypi.tuna.tsinghua.edu.cn/simple/; do
    code=$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -s -m 10 -o /dev/null -w '%{http_code}' "$u" 2>&1)
    echo "$u -> $code"
  done

  echo
  echo "===== 3. 184 是否有外网/能否 ssh ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 '
    echo "184 hostname=$(hostname)"
    for u in https://hf-mirror.com https://modelscope.cn https://huggingface.co; do
      code=$(curl -s -m 10 -o /dev/null -w "%{http_code}" "$u" 2>&1)
      echo "184 $u -> $code"
    done
    ls /home/models/141.61.11.192.bak/ 2>/dev/null
  ' 2>&1 | head -15

  echo
  echo "===== 4. 203 是否能 ssh / 有外网 ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.203 '
    echo "203 hostname=$(hostname)"
    for u in https://hf-mirror.com https://modelscope.cn https://huggingface.co; do
      code=$(curl -s -m 10 -o /dev/null -w "%{http_code}" "$u" 2>&1)
      echo "203 $u -> $code"
    done
  ' 2>&1 | head -10

  echo
  echo "===== 5. 当前下载进程/日志 ====="
  pgrep -af 'snapshot_download|huggingface' | grep -v pgrep | head -3 || echo "无下载进程"
  tail -5 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null || echo "无模型目录"
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
