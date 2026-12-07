#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。模型部署预检：目录/磁盘/代理连通性/hf 工具/到 32 的连通性。
#       不下载、不创建模型目录、不改任何配置。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PROXY="http://141.1.61.31:3129"
NO_PROXY="localhost,127.0.0.*,10.*,192.168.*,*.local,*.huawei.com,*.athuawei.com,141.61.16.5,141.61.0.0/16"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 三模型部署只读预检"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 1. 磁盘与现有目录 =="
  df -h / /home /home/model 2>/dev/null
  ls -ld /home/model /home/model/ts /home/qch 2>/dev/null || echo "部分目录不存在"
  echo "-- /home 下已有模型目录 --"
  find /home -maxdepth 4 \( -name 'Qwen3-0.6B' -o -name 'bert-base-uncased' -o -name 'din_mmoe' \) -type d 2>/dev/null | head -20

  echo "== 2. 代理与下载源连通性 =="
  ls -l /home/qch/env/set_proxy.sh 2>/dev/null || echo "set_proxy.sh 不存在"
  echo "-- 只列变量名，不打印值 --"
  grep -oE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' /home/qch/env/set_proxy.sh 2>/dev/null | tr -d ' =' | head -20
  set +x
  . /home/qch/env/set_proxy.sh >/dev/null 2>&1 || echo "source set_proxy.sh 失败"
  set -x
  echo "http_proxy=${http_proxy:+已设置} https_proxy=${https_proxy:+已设置} no_proxy=${no_proxy:+已设置} HF_ENDPOINT=${HF_ENDPOINT:-未设置}"
  for url in https://modelscope.cn https://gitcode.com https://hf-mirror.com https://pypi.org/simple/; do
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "$url" 2>/dev/null)
    echo "via-env $url -> ${code:-ERR}"
  done
  for url in https://modelscope.cn https://gitcode.com; do
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 --noproxy '*' "$url" 2>/dev/null)
    echo "direct $url -> ${code:-ERR}"
  done

  echo "== 3. 下载工具与 Python =="
  command -v python3 curl wget git git-lfs 2>&1 | head -6
  python3 -c 'import sys; print(sys.version)' 2>/dev/null
  python3 -c 'import huggingface_hub as h; print("huggingface_hub", h.__version__)' 2>/dev/null || echo "huggingface_hub 未安装"
  command -v hf 2>/dev/null || echo "hf CLI 不存在"

  echo "== 4. 到 32 的连通性 =="
  timeout 5 bash -c '</dev/tcp/47.114.79.32/2224' 2>/dev/null && echo "32:2224 TCP 可达" || echo "32:2224 TCP 不可达"
  command -v ssh rsync 2>&1 | head -2

  echo "== 5. 宿主是否已有模型缓存 =="
  ls -ld /root/.cache/huggingface /home/*/.cache/huggingface 2>/dev/null || echo "无 HF 缓存目录"

  # ---- 命令结束 ----

  set +x
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
