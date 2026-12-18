#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 184 上找 10/30 之前的 vllmBench 9case 数据，定位是否做过
#   绑核 / 非绑核（CPU_RANGE）的原始数据对比，或总结出来的 md 文档。
#   只看 /home/huawei_ts_program 和 /home/qch 两个路径（另附其它用户目录的目录名线索）。
#   不改文件、不跑 GPU、不碰容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CUTOFF="2026-11-01"   # 10/30 之前（含 10/30）

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找 10/30 前的 9case 绑核/非绑核数据与文档"

  echo
  echo "== 1. 两个路径下的 vllmBench 目录 =="
  for root in /home/huawei_ts_program /home/qch; do
    [ -d "$root" ] || { echo "-- $root 不存在"; continue; }
    echo "-- $root --"
    ls -la "$root" 2>/dev/null | head -30
    echo "  [find vllmBench 目录]"
    find "$root" -maxdepth 4 -type d -iname "*vllmBench*" 2>/dev/null | head -20
  done

  echo
  echo "== 2. 10/30 前的运行目录（按时间，含子目录）=="
  for root in /home/huawei_ts_program /home/qch; do
    [ -d "$root" ] || continue
    echo "-- $root（mtime 早于 $CUTOFF 的 vllmBench 目录）--"
    find "$root" -maxdepth 6 -type d -iname "*vllmBench*" -not -path "*/.git/*" ! -newermt "$CUTOFF" 2>/dev/null | head -30
  done

  echo
  echo "== 3. 10/30 前日志里 CPU_RANGE 的取值分布 =="
  find /home/huawei_ts_program /home/qch -maxdepth 6 -type f \( -name "*.log" -o -name "*.txt" -o -name "*.md" \) \
       ! -newermt "$CUTOFF" 2>/dev/null \
    | xargs -r grep -hoE "CPU_RANGE=[^ |\"']+" 2>/dev/null | sort | uniq -c | sort -rn | head -15

  echo
  echo "== 4. 有没有名字里带 bind/affinity/pin 的目录（10/30 前）=="
  find /home/huawei_ts_program /home/qch -maxdepth 5 -type d \
       \( -iname "*bind*" -o -iname "*affin*" -o -iname "*pin*" \) \
       ! -path "*/.git/*" ! -newermt "$CUTOFF" 2>/dev/null | head -20

  echo
  echo "== 5. 10/30 前的 md/txt 里提到 绑核 / affinit / CPU_RANGE 的 =="
  find /home/huawei_ts_program /home/qch -maxdepth 6 -type f \( -name "*.md" -o -name "*.txt" \) \
       ! -newermt "$CUTOFF" 2>/dev/null | grep -viE "site-packages|node_modules|/usr/|vllm_topdown|/rust/|gperftools|third_party" \
    | xargs -r grep -liE "绑核|affin|CPU_RANGE|taskset" 2>/dev/null | head -25

  echo
  echo "== 6. 10/30 前的 9case 运行目录（有 >=9 个 bs8_in*_out*.json）=="
  for root in /home/huawei_ts_program /home/qch; do
    [ -d "$root" ] || continue
    find "$root" -maxdepth 6 -type d ! -newermt "$CUTOFF" -not -path "*/.git/*" 2>/dev/null | while read -r d; do
      n=$(ls "$d"/bs8_in*_out*.json 2>/dev/null | wc -l)
      [ "$n" -ge 9 ] && echo "  $d (json=$n)"
    done | head -30
  done

  echo
  echo "== 7. 10/30 前 vllmBench 脚本的 CPU_RANGE 默认值 =="
  find /home/huawei_ts_program /home/qch -maxdepth 5 -type f -name "vllmBench_lite*.sh" ! -newermt "$CUTOFF" 2>/dev/null \
    | while read -r f; do
        v=$(grep -m1 -E "^CPU_RANGE=" "$f" 2>/dev/null)
        echo "  $(basename "$f"): ${v:-（无 CPU_RANGE 行）}"
      done | sort -u | head -25

  echo
  echo "== 8. 其它用户主目录的 vllmBench 线索（只列名字）=="
  ls -d /home/*/ 2>/dev/null | grep -vE "huawei_ts_program|qch/" | while read -r h; do
    find "$h" -maxdepth 3 -type d -iname "*vllmBench*" 2>/dev/null | head -3
  done | head -20

  echo
  echo "### 完成：只读。日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
