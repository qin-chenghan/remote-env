#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。235 探查 8B 模型获取途径（下载记录/网络/其他机器可达性/zip/缓存）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 找 8B 模型来源"
  echo

  echo "===== 1. 32B 下载记录（看渠道/地址） ====="
  head -60 /home/models/download.log 2>/dev/null
  echo "-- tail --"
  tail -20 /home/models/download.log 2>/dev/null

  echo
  echo "===== 2. 全盘找 8b / qwen3-8b / 小模型 ====="
  find /home /data* /opt /root /tmp -maxdepth 4 \( -iname '*qwen3*8b*' -o -iname '*Qwen3-4B*' -o -iname '*0.6B*' \) 2>/dev/null | head -30
  echo "-- /home 下目录一览 --"
  ls -la /home 2>/dev/null | head -30
  ls -la /home/models 2>/dev/null

  echo
  echo "===== 3. 网络 / 代理 / 到其他机器 ====="
  env | grep -i proxy || echo "无 proxy 环境变量"
  cat /etc/profile.d/*proxy* 2>/dev/null | head -10
  echo "-- 到 192 / 32 / 203 连通性（ssh 端口探测，只读） --"
  for ip in 47.114.79.32 192.168.25.192 192.168.25.84; do
    timeout 3 bash -c "echo > /dev/tcp/$ip/22" 2>/dev/null && echo "$ip:22 open" || echo "$ip:22 unreachable"
  done
  echo "-- 本地内网 SSH 配置 --"
  ls ~/.ssh/ 2>/dev/null; cat ~/.ssh/config 2>/dev/null | head -30

  echo
  echo "===== 4. 其他机器是否有 8B 模型（通过 32/192 通道？这里只看本地挂载/共享） ====="
  mount | grep -Ei 'nfs|cifs|smb|192\.168' | head -10
  ls /data 2>/dev/null | head
  ls /data-hdd 2>/dev/null | head
  ls /data-ssd 2>/dev/null | head

  echo
  echo "===== 5. 容器内 /opt/corex311 是否可用（上轮 43/46 行有报错） ====="
  docker exec corex5-v0.23.0 bash -lc '
    ls -la /home/z00992651/opt/corex311/bin/python3* 2>/dev/null
    /home/z00992651/opt/corex311/bin/python3 -V 2>&1
    /home/z00992651/opt/corex311/bin/python3 -c "import vllm,torch;print(\"z009 corex311 vllm\",vllm.__version__,\"torch\",torch.__version__)" 2>&1 | tail -3
    echo "-- pgo venv --"
    /home/qch/opt/corex311-cpython-vllm/bin/python3 -V 2>&1
    /home/qch/opt/corex311-cpython-vllm/bin/python3 -c "import vllm,torch;print(\"pgo vllm\",vllm.__version__,\"torch\",torch.__version__)" 2>&1 | tail -3
  ' 2>&1 | head -30

  echo
  echo "===== 6. 容器/镜像列表（是否已有含小模型的镜像或挂载） ====="
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' 2>/dev/null | head -10
  docker inspect corex5-v0.23.0 --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}' 2>/dev/null | head -20

  echo
  echo "### 完成：235 找 8B 来源"
} 2>&1 | tee "$OUT"
