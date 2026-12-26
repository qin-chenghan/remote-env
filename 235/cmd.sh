#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（部署脚本 + 后台启动采集，不改环境）。
#   采 235 TP2 ixsys-opt（3 case：1/2048、2048/1、1024/1024），与 32 的
#   tp2-ixsys-opt_20261220_212850（cpython-vllm，干净）做 opt 对 opt 对齐。
#   先预检 ixsys 二进制；不在就只报告不启动。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TP2="$DIR/payload/tp2"
CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
ROOT=$P/vllmBench-tp2-final

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署并后台启动 235 TP2 ixsys-opt（3 case）"
  echo

  echo "===== 1. 只读预检（ixsys / 端口 / GPU / 进程） ====="
  docker exec "$CT" bash -lc "
    echo '-- ixsys --'
    ls -l /usr/local/corex/bin/ixsys 2>&1 || echo 'NO ixsys at /usr/local/corex/bin/ixsys'
    command -v ixsys 2>/dev/null || true
    echo '-- 端口 --'
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
    echo '-- GPU --'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
    echo '-- 进程 --'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*|*ixsys*) echo \"\$pid \${cl:0:110}\";; esac; done | head -5
    echo '-- 磁盘 --'
    df -h /home | tail -1
    echo '-- 已有 opt 产物 --'
    ls -d $ROOT/tp2-torch-opt_* 2>/dev/null
  " 2>&1
  echo

  echo "===== 2. 部署脚本 ====="
  cp -f "$TP2/vllmBench_lite_ixsys_opt_tp2.sh" "$P/vllmBench_lite_ixsys_opt_tp2.sh"
  chmod +x "$P/vllmBench_lite_ixsys_opt_tp2.sh"
  bash -n "$P/vllmBench_lite_ixsys_opt_tp2.sh" && echo "syntax OK"
  grep -nE '^(MODE|PREFIX|GPU_LIST|CPU_RANGE|ROOT|TEST_ID|IXSYS_BIN|IXSYS_DEFER)=' "$P/vllmBench_lite_ixsys_opt_tp2.sh"
  echo

  echo "===== 3. 后台启动（容器内 nohup） ====="
  docker exec "$CT" bash -lc "
    cd $P
    if [ ! -x /usr/local/corex/bin/ixsys ] && ! command -v ixsys >/dev/null 2>&1; then
      echo 'NO_IXSYS: 不启动'
      exit 0
    fi
    nohup bash $P/vllmBench_lite_ixsys_opt_tp2.sh > $P/ixsys_opt_235_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 20
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "
    pgrep -af 'vllmBench_lite_ixsys_opt_tp2|ixsys' | grep -v pgrep | head -5 || true
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -3
  " 2>&1
  echo "-- nohup 日志 --"
  docker exec "$CT" bash -lc "tail -12 $P/ixsys_opt_235_nohup.log 2>/dev/null" 2>&1
  echo
  echo "### 完成：235 TP2 ixsys-opt 启动检查"
} 2>&1 | tee "$OUT"
