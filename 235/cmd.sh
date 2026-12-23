#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。把 opt payload（plugins/r14/torch_fastpath）解到 /home/qch/plugins；只读检查 r14 baseline/THP/工具/代理。
# 注意：base 9 case 正在跑，本次不做编译、不碰 GPU/服务。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
PLUG=$H/plugins
PAY="$DIR/opt_payload"
VENV=/home/z00992651/opt/corex311
SP=$VENV/lib/python3.11/site-packages

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署 opt payload 到 /home/qch/plugins + 只读前置检查（不编译）"
  echo

  echo "===== 1. payload 校验 ====="
  ls -la "$PAY" 2>/dev/null
  sha256sum "$PAY"/* 2>/dev/null

  echo
  echo "===== 2. 解包到 $PLUG ====="
  mkdir -p "$PLUG"
  echo "-- plugins_payload.tgz --"
  tar xzf "$PAY/plugins_payload.tgz" -C "$PLUG" && echo "unpacked plugins_payload"
  echo "-- r14.zip --"
  rm -rf "$PLUG/r14" && mkdir -p "$PLUG/r14"
  unzip -q -o "$PAY/r14.zip" -d "$PLUG/r14" && echo "unpacked r14"
  echo "-- torch_fastpath whl（仅备份，不安装）--"
  cp -f "$PAY"/torch_module_attr_fastpath-*.whl "$PLUG/" 2>/dev/null || true
  echo "-- 目录树（2 层）--"
  find "$PLUG" -maxdepth 2 -type d | sort | head -40
  echo "-- r14 内容 --"
  ls "$PLUG/r14"/*/ 2>/dev/null | head -20

  echo
  echo "===== 3. r14 baseline 哈希（5 个文件） ====="
  for f in vllm/envs.py vllm/v1/worker/gpu_model_runner.py vllm/v1/attention/backends/ilu_flash_attn.py vllm/config/compilation.py vllm/model_executor/layers/logits_processor.py; do
    if [ -f "$SP/$f" ]; then echo "$(sha256sum "$SP/$f" | cut -d' ' -f1)  $f"; else echo "MISS  $f"; fi
  done
  echo "-- 期望（r14 MANIFEST baseline）--"
  cat <<'X'
24e2e0aff019ca4a1f05517dfdba3764139fb775896e22904114715b258323bb  vllm/envs.py
ff9f2df42976347b85fbd6e12623b217e1beda6d5248a5662b3cf397eacaef59  vllm/v1/worker/gpu_model_runner.py
469e7198cfeb81135a7e043fa7ad885d8433571c7a629f30bd3057eff16e36cd  vllm/v1/attention/backends/ilu_flash_attn.py
608629bb70d6f66f7250c31e3af4333e9a10c86f7c3ef5b84527d4166b44b4d3  vllm/config/compilation.py
d6dfec7287020d587f4a4d475ce113c383b2eb55afe5ae9b0e037df2e2d13310  vllm/model_executor/layers/logits_processor.py
X

  echo
  echo "===== 4. THP / 工具 / 代理 ====="
  echo "enabled=$(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)"
  echo "hpage_pmd_size=$(cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size 2>/dev/null)"
  echo "HugePages_Total=$(grep HugePages_Total /proc/meminfo 2>/dev/null)"
  echo "-- 容器内编译工具 --"
  docker exec corex5-v0.23.0 bash -lc '
    for c in gcc g++ cmake make ninja unzip; do printf "%-8s " $c; command -v $c || echo MISS; done
    ls /home/z00992651/opt/python-3.11.6/include/python3.11/Python.h 2>&1
    ls /home/z00992651/opt/corex311/include/python3.11/Python.h 2>&1
  ' 2>&1 | head -20
  echo "-- 代理 --"
  ls -la $H/env 2>/dev/null; cat $H/env/set_proxy.sh 2>/dev/null | head -10
  echo "-- hugetext / mimalloc 源码（全盘搜）--"
  find /home /data /opt /usr/local -maxdepth 5 \( -iname "*hugetext*" -o -iname "*mimalloc*" \) 2>/dev/null | grep -vE "vllmBench|hugetext_report" | head -20

  echo
  echo "===== 5. 已装组件检查 ====="
  ls "$SP" 2>/dev/null | grep -iE "host_opt|torch_module_attr|hugetext|prefill_fuse|qkkv" | head
  ls -la "$SP/.host-opt-pr-backup" 2>/dev/null | head -3 || echo "无 .host-opt-pr-backup"

  echo
  echo "### 完成：opt payload 部署 + 前置检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
