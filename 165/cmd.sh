#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。上一轮访问镜像站返回 000（连接未建立），且 curl -s 把错误隐藏了。
#   三个小请求把真实原因查清，每个几秒钟，不下载镜像数据：
#   1) 经代理访问镜像站 quay.nju.edu.cn，打印完整错误；
#   2) 经代理访问 quay.io，作为对照（此前可通）；
#   3) 经代理请求 quay.io 上一个镜像层、不跟随跳转，查出层数据被跳转到哪个主机，
#      再测代理能否连上该主机——这是此前“清单能取、层数据卡住”的位置。
#   不改配置、不导入镜像、不碰任何容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

REPO=ascend/vllm-ascend
TAG=v0.23.0-openeuler
PROBE=/home/qch/images/.probe

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 代理连通性诊断（只读）"

  set +x
  # shellcheck disable=SC1090
  source /home/qch/env/set_proxy.sh
  set -x
  mkdir -p "$PROBE"

  echo
  echo "== 1. 经代理访问镜像站（显示完整错误）=="
  for u in "https://quay.nju.edu.cn/v2/" "https://quay.nju.edu.cn/v2/auth?service=quay.nju.edu.cn&scope=repository:${REPO}:pull"; do
    echo "-- $u"
    curl -k -sS -o /dev/null -w 'http=%{http_code} 耗时=%{time_total}s\n' --max-time 20 "$u" 2>&1 | sed 's/^/   /'
  done
  echo "-- 不跳过证书时 --"
  curl -sS -o /dev/null -w 'http=%{http_code}\n' --max-time 20 "https://quay.nju.edu.cn/v2/" 2>&1 | sed 's/^/   /' | cut -c1-200

  echo
  echo "== 2. 经代理访问 quay.io（对照）=="
  curl -k -sS -o /dev/null -w 'http=%{http_code} 耗时=%{time_total}s\n' --max-time 20 "https://quay.io/v2/" 2>&1 | sed 's/^/   /'

  echo
  echo "== 3. quay.io 的层数据跳转到哪里 =="
  curl -k -sS --max-time 30 -o "$PROBE/token.json" \
    "https://quay.io/v2/auth?service=quay.io&scope=repository:${REPO}:pull" 2>&1 | sed 's/^/   /'
  TOK=$(python3 -c "import json;print(json.load(open('$PROBE/token.json')).get('token',''))" 2>/dev/null)
  echo "token 长度=${#TOK}"
  curl -k -sS --max-time 30 -H "Authorization: Bearer $TOK" \
    -H "Accept: application/vnd.oci.image.index.v1+json" \
    "https://quay.io/v2/${REPO}/manifests/$TAG" -o "$PROBE/index.json" 2>&1 | sed 's/^/   /'
  ARM=$(python3 -c "
import json
d=json.load(open('$PROBE/index.json'))
print(next(m['digest'] for m in d['manifests'] if m.get('platform',{}).get('architecture')=='arm64'))" 2>&1)
  echo "arm64 清单=${ARM:0:31}"
  curl -k -sS --max-time 30 -H "Authorization: Bearer $TOK" \
    -H "Accept: application/vnd.oci.image.manifest.v1+json" \
    "https://quay.io/v2/${REPO}/manifests/$ARM" -o "$PROBE/manifest.json" 2>&1 | sed 's/^/   /'
  read -r DG SIZE < <(python3 - "$PROBE/manifest.json" <<'PY'
import json, sys
ls = json.load(open(sys.argv[1]))["layers"]
t = min(ls, key=lambda l: abs(l["size"] - 64_000_000))
print(t["digest"], t["size"])
PY
)
  echo "测试层=${DG:0:19} 大小=$SIZE"
  echo "-- 不跟随跳转，取响应头 --"
  curl -k -sS -I --max-time 30 -H "Authorization: Bearer $TOK" \
    "https://quay.io/v2/${REPO}/blobs/$DG" 2>&1 > "$PROBE/head.txt"
  grep -iE "^HTTP|^location" "$PROBE/head.txt" | sed -E 's#(\?).*#\1<查询参数已省略>#' | sed 's/^/   /' | cut -c1-220
  LOC=$(grep -i "^location:" "$PROBE/head.txt" | head -1 | sed -E 's/^[Ll]ocation:[[:space:]]*//' | tr -d '\r')
  HOST=$(echo "$LOC" | sed -E 's#^[a-z]+://##; s#/.*$##')
  echo "跳转目标主机=$HOST"
  if [ -n "$HOST" ]; then
    echo "-- 经代理连接该主机（不跟随跳转的那次请求本身）--"
    curl -k -sS -o "$PROBE/layer.bin" --max-time 45 -H "Authorization: Bearer $TOK" \
      -w 'http=%{http_code} 已传=%{size_download} 字节 速度=%{speed_download} B/s 耗时=%{time_total}s\n' \
      "$LOC" 2>&1 | sed 's/^/   /' | cut -c1-200
    echo "落盘=$(wc -c < "$PROBE/layer.bin" 2>/dev/null || echo 0) 字节（测试层共 $SIZE 字节）"
  fi

  rm -rf "$PROBE"
  echo
  echo "### 完成：只读诊断。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
