#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 系统是否有 python3.11（决定建 venv 的方式），及容器内 py 现状。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) os=$(grep -oP 'PRETTY_NAME=\"\K[^\"]+' /etc/os-release 2>/dev/null)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 系统 py3.11 探测"

  echo
  echo "===== 1. 系统 python 解释器 ====="
  which -a python3.11 python3 python 2>/dev/null
  ls -l /usr/bin/python3* 2>/dev/null
  /usr/bin/python3 -V 2>&1

  echo
  echo "===== 2. dnf 是否有 python3.11 包 ====="
  dnf list --available 'python3.11*' 2>/dev/null | head -8 || echo "dnf 查询失败"
  dnf list installed 'python3.11*' 2>/dev/null | head -5

  echo
  echo "===== 3. 容器内 py 现状（corex5-py311）====="
  docker exec corex5-py311 bash -lc '
    echo "python3: $(python3 -V 2>&1) @ $(which python3)";
    echo "python3.11: $(which python3.11 2>/dev/null || echo 无)";
    echo "-- /opt --"; ls -1 /opt 2>/dev/null | head;
  ' 2>&1 | head -20

  echo
  echo "===== 4. FTP 上的 py3.11 wheel（用于建 venv 后装包）——本机能否连 FTP ====="
  echo "（离线判断：只需确认 FTP apps/py3.11 存在，已在本地确认过；此处看本机网络）"
  timeout 5 bash -c 'cat < /dev/null > /dev/tcp/iftp.iluvatar.com.cn/29880' 2>&1 && echo "FTP:29880 可达" || echo "FTP:29880 不可达（可能需要代理）"

  echo
  echo "===== 5. python3.11 -m venv 是否可用（需 ensurepip）====="
  /usr/bin/python3.11 -m venv --help >/dev/null 2>&1 && echo "python3.11 -m venv 可用" || echo "无 python3.11 或 venv 不可用"
  /usr/bin/python3.11 -c 'import ensurepip; print("ensurepip OK")' 2>&1 | head -2
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
