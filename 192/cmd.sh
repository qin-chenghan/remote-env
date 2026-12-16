#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。测国内 pip 源经代理能否连通（选最合适的源）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：测国内 pip 源(经代理)"

  echo
  echo "===== 1. 当前 pip 进程还在? ====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,args | grep -E 'install_in_container|pip' | grep -v grep | head -3"

  echo
  echo "===== 2. 测国内源（容器内经代理）====="
  docker exec "$CT" bash -lc '
    export http_proxy=http://141.1.20.184:3129 https_proxy=http://141.1.20.184:3129
    for u in \
      https://pypi.tuna.tsinghua.edu.cn/simple/ \
      https://mirrors.aliyun.com/pypi/simple/ \
      https://mirrors.cloud.tencent.com/pypi/simple/ \
      https://pypi.mirrors.ustc.edu.cn/simple/ \
      https://mirrors.huaweicloud.com/repository/pypi/simple/ ; do
      s=$(timeout 12 python3 -c "import urllib.request,sys; print(urllib.request.urlopen(\"$u\",timeout=10).status)" 2>/dev/null)
      echo "$u -> ${s:-FAIL}"
    done
  ' 2>&1 | head -15

  echo
  echo "===== 3. 测国内源（直连，不走代理，看是否更快）====="
  docker exec "$CT" bash -lc '
    env -u http_proxy -u https_proxy bash -lc "
      for u in https://pypi.tuna.tsinghua.edu.cn/simple/ https://mirrors.aliyun.com/pypi/simple/ ; do
        s=\$(timeout 8 python3 -c \"import urllib.request; print(urllib.request.urlopen(\\\"\$u\\\",timeout=6).status)\" 2>/dev/null)
        echo \"直连 \$u -> \${s:-FAIL}\"
      done
    "
  ' 2>&1 | head -10

  echo
  echo "===== 4. 当前 pip 进度（已装 dist-info 数）====="
  docker exec "$CT" bash -lc '
    SP=/opt/corex311/lib/python3.11/site-packages
    echo "dist-info 数: $(ls -d $SP/*.dist-info 2>/dev/null | wc -l)"
    echo "requirements 行数: $(grep -vcE "^\s*(#|$)" /home/qch/env/corex5-py311-x86_64-20261105/requirements.txt)"
  '
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
