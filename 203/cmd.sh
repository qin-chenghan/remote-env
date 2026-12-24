#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。203 opt 部署第 1 步：
#   1) 启动旧 dockerd + corex5-py311（若未启动）
#   2) 部署 opt payload 到 /home/qch/plugins（plugins/r14/hugetext/mimalloc）
#   3) 部署 PGO 脚本，解 CPython 3.11.6 源码到 /home/qch/pgo
#   4) 后台启动 G1（插桩 + LTO）构建
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
H=/home/qch
PLUG=$H/plugins
PGO=$H/pgo
PAY=$DIR/opt_payload
PGOSRC=$DIR/pgo

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：203 opt 部署第 1 步（payload + PGO G1）"
  echo

  echo "===== 1. 旧 dockerd + 容器 ====="
  [ -f /tmp/docker-old-daemon.json ] || echo '{"data-root": "/home/docker"}' > /tmp/docker-old-daemon.json
  if ! $DOLD info >/dev/null 2>&1; then
    nohup dockerd --config-file=/tmp/docker-old-daemon.json -H unix:///var/run/docker-old.sock \
      --pidfile=/var/run/docker-old.pid --exec-root=/tmp/docker-old-exec \
      --iptables=false --ip-forward=false --bridge=none >/tmp/dockerd-old.log 2>&1 &
    sleep 6
  fi
  $DOLD start $CT 2>/dev/null || true
  sleep 3
  $DOLD ps --format '{{.Names}}\t{{.Status}}' | head -3

  echo
  echo "===== 2. 部署 opt payload 到 $PLUG ====="
  ls -la $PAY
  mkdir -p $PLUG
  echo "-- plugins_payload.tgz --"
  tar xzf $PAY/plugins_payload.tgz -C $PLUG && echo unpacked
  echo "-- r14.zip --"
  rm -rf $PLUG/r14 && mkdir -p $PLUG/r14 && unzip -q -o $PAY/r14.zip -d $PLUG/r14 && echo unpacked
  echo "-- hugetext_20261112.zip --"
  mkdir -p $PLUG/hugetext && cp -f $PAY/hugetext_20261112.zip $PLUG/hugetext/
  (cd $PLUG/hugetext && unzip -q -o hugetext_20261112.zip && echo unpacked)
  echo "-- mimalloc-3.6.1.tar.gz --"
  mkdir -p $PLUG/mimalloc && cp -f $PAY/mimalloc-3.6.1.tar.gz $PLUG/mimalloc/
  (cd $PLUG/mimalloc && tar xzf mimalloc-3.6.1.tar.gz && echo unpacked)
  echo "-- 目录树（2 层）--"
  find $PLUG -maxdepth 2 -type d | sort | head -30

  echo
  echo "===== 3. 部署 PGO 脚本 + CPython 源码 ====="
  mkdir -p $PGO
  cp -f $PGOSRC/pgo_g1_build.sh $PGOSRC/pgo_v1_build.sh $PGO/
  chmod +x $PGO/pgo_*.sh
  bash -n $PGO/pgo_g1_build.sh && bash -n $PGO/pgo_v1_build.sh && echo "scripts syntax OK"
  SRC_TAR=/home/z30059427/corex5-py311-x86_64-20261105/Python-3.11.6.tar.xz
  ls -la $SRC_TAR
  if [ ! -d "$PGO/Python-3.11.6" ]; then
    cp -f $SRC_TAR $PGO/ && (cd $PGO && tar xf Python-3.11.6.tar.xz) && echo "extracted"
  else
    echo "Python-3.11.6 exists"
  fi
  ls -d $PGO/Python-3.11.6

  echo
  echo "===== 4. 后台启动 G1 构建（容器内） ====="
  $DOLD exec -d $CT bash -lc "
    export JOBS=\$(nproc)
    nohup bash $PGO/pgo_g1_build.sh > $PGO/pgo_g1_build.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'configure|make|gcc|pgo_g1' | grep -v grep | head -4"
  echo "-- 日志头 --"
  $DOLD exec $CT bash -lc "tail -8 $PGO/pgo_g1_build.log 2>/dev/null"

  echo
  echo "### 完成：203 opt 部署第 1 步"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
