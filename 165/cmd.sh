#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读 + 清理重复的下载进程**。
#   日志显示 13:55 那次运行已进入全量下载，14:05 又启动了一次主脚本。两个下载进程
#   会抢同一条代理链路并写同一批文件。这里：
#   1) 列出正在运行的下载进程；
#   2) 若多于一个，只结束启动较晚的那些，保留最早的那个；
#   3) 显示下载进度（已完成的层、正在下载的层、整机收包速度）。
#   不启动新的下载、不导入镜像、不碰任何容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 下载进度检查 + 清理重复下载进程"

  echo
  echo "== 1. 正在运行的下载进程 =="
  # 只匹配下载脚本本身，不匹配本脚本；按启动时间从早到晚排列
  mapfile -t PIDS < <(ps -eo pid=,etimes=,args= | grep "[i]mage_pull\.py" | awk '{print $2, $1}' | sort -n | awk '{print $1}')
  n=${#PIDS[@]}
  if (( n == 0 )); then
    echo "没有下载进程在运行"
  else
    i=0
    for p in "${PIDS[@]}"; do
      i=$((i+1))
      et=$(ps -o etime= -p "$p" | tr -d ' ')
      echo "  #$i pid=$p 已运行=$et"
    done
    if (( n > 1 )); then
      echo "-- 发现 $n 个下载进程，结束除最早一个之外的其余进程 --"
      for p in "${PIDS[@]:1}"; do
        kill "$p" 2>/dev/null && echo "  已结束 pid=$p"
      done
      sleep 1
      echo "-- 保留的进程 --"
      ps -eo pid,etime,args | grep "[i]mage_pull\.py" | cut -c1-140
    else
      echo "只有一个下载进程，正常，不处理"
    fi
  fi

  echo
  echo "== 2. 下载进度 =="
  B=/home/qch/images/vllm-ascend-v0.23.0-openeuler.tar.blobs
  if [ -d "$B" ]; then
    done_n=$(find "$B" -maxdepth 1 -type f ! -name "*.part" | wc -l)
    part_n=$(find "$B" -maxdepth 1 -name "*.part" | wc -l)
    echo "已完成的层: $done_n / 17（16 层 + 1 个配置文件）"
    echo "正在下载的层: $part_n 个"
    find "$B" -maxdepth 1 -name "*.part" -printf '  %s 字节  %f\n' 2>/dev/null | awk '{printf "  %.1f MB  %s\n", $1/1e6, $3}' | cut -c1-80
    echo "已落盘总量: $(du -sh "$B" 2>/dev/null | cut -f1)（压缩后共 6.89 GB）"
  else
    echo "尚未创建下载目录 $B"
  fi
  echo "-- 10 秒内正在下载的层增长量 --"
  if [ -d "$B" ]; then
    a=$(du -sb "$B" | cut -f1); sleep 10; b=$(du -sb "$B" | cut -f1)
    awk -v a="$a" -v b="$b" 'BEGIN{printf "增长 %.1f MB，约 %.2f MB/s\n", (b-a)/1e6, (b-a)/10/1e6}'
  fi

  echo
  echo "== 3. 打包文件与镜像 =="
  ls -la /home/qch/images/*.tar 2>/dev/null || echo "尚未生成打包文件（全部层下载完成后才会生成）"
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' | grep -x "quay.io/ascend/vllm-ascend:v0.23.0-openeuler" || echo "镜像尚未导入"

  echo
  echo "### 完成：请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
