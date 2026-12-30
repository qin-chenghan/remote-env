#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132 安装 NVIDIA 595.84 驱动（变体 B：打在解包后的 kernel-open 源码上）。
#   openEuler 6.6.0-132 把 shrinker_alloc/free/register 的接口改成 struct shrinker_v2，
#   NVIDIA 595.84 的 conftest 只探测了函数名字，营养代码按上游 struct shrinker * 写 → 编译失败。
#   方案 A（优先）：nv-vm.c 里 #undef NV_SHRINKER_ALLOC_PRESENT，走 openEuler 保留的
#     旧内嵌 struct shrinker + register_shrinker/unregister_shrinker 兼容路径；
#   方案 B（回退）：把 nv-vm.c 里的 struct shrinker 改成 typedef 到 struct shrinker_v2。
#   先解包 -> 补丁 -> 从解包目录直接跑 nvidia-installer --silent -> 验证 nvidia-smi。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

RUN=/home/qch/transfer/NVIDIA-Linux-aarch64-595.84.run
RUN_SHA=1a5a0d74315f997155bb814094d364daacea2cebb0d8de4229ab4a91c4ab4319
EXDIR=/tmp/nvidia-drv-59584
I_OUT=/tmp/nvidia-installer-out-18132.txt

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：驱动安装（kernel-open nv-vm.c shrinker 兼容补丁）"
  echo

  echo "===== 0. 前置检查与清理 ====="
  pkill -f "NVIDIA-Linux-aarch64-595\.84\.run" 2>/dev/null; true
  rm -f /root/transfer/NVIDIA-Linux-aarch64-595.84.run /root/transfer/dl_18132.log
  echo "$RUN_SHA  $RUN" | sha256sum -c - 2>&1 || { echo "!! sha256 不匹配"; exit 11; }
  echo "kernel=$(uname -r)"
  echo "build=$(readlink -f /lib/modules/$(uname -r)/build)"
  echo "-- Module.symvers shrinker 符号 --"
  grep -E 'register_shrinker|unregister_shrinker|shrinker_alloc|shrinker_free|shrinker_register' \
    /usr/src/kernels/$(uname -r)/Module.symvers 2>/dev/null | head -10 || echo "(Module.symvers 无匹配)"
  echo "-- CONFIG_DEBUG_INFO_BTF --"
  grep -E 'CONFIG_DEBUG_INFO_BTF|CONFIG_DEBUG_INFO_BTF_MODULES|CONFIG_DEBUG_INFO=' \
    /usr/src/kernels/$(uname -r)/.config 2>/dev/null | head -6
  echo

  echo "===== 1. 解包 .run（不执行安装器）====="
  rm -rf "$EXDIR"; mkdir -p "$EXDIR"
  ( cd "$EXDIR" && sh "$RUN" --extract-only ) 2>&1 | tail -5
  echo "extract_rc=$?"
  echo "-- 解包结果 --"
  ls -la "$EXDIR" | head -20
  SRC=$(ls -d "$EXDIR"/NVIDIA-Linux-aarch64-* 2>/dev/null | head -1)
  echo "SRC=$SRC"
  ls "$SRC" 2>/dev/null | head -30
  NVVM="$SRC/kernel-open/nvidia/nv-vm.c"
  [[ -f "$NVVM" ]] || { echo "!! 找不到 $NVVM"; exit 12; }
  cp -f "$NVVM" "$NVVM.orig"
  echo "nv-vm.c lines=$(wc -l < "$NVVM")"
  echo

  run_installer() {
    local tag="$1"
    echo "-- [$tag] nvidia-installer --silent --"
    ( cd "$SRC" && ./nvidia-installer --silent --disable-nouveau --no-nouveau-check \
        --no-cc-version-check --ui=none ) > "$I_OUT" 2>&1
    local rc=$?
    echo "installer_rc($tag)=$rc"
    tail -25 "$I_OUT" 2>/dev/null
    echo "-- installer log 尾部 --"
    tail -30 /var/log/nvidia-installer.log 2>/dev/null || echo "(无 /var/log/nvidia-installer.log)"
    return $rc
  }

  verify() {
    echo "-- verify: lsmod --"
    lsmod 2>/dev/null | grep -E '^(nvidia|nouveau)' || echo "(无 nvidia 模块)"
    echo "-- verify: /dev/nvidia* --"
    ls -la /dev/nvidia* 2>&1 | head -10
    echo "-- verify: nvidia-smi --"
    nvidia-smi 2>&1 | head -25
    echo "-- verify: dmesg nvidia --"
    dmesg 2>/dev/null | grep -iE 'nvidia|NVRM' | tail -10 || echo "(无)"
  }

  echo "===== 2. 方案 A：nv-vm.c 强制走旧 struct shrinker 兼容路径 ====="
  python3 - "$NVVM" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
m=re.search(r'#include "nv-reg\.h"\n', s)
assert m, 'anchor not found'
ins = m.group(0) + '\n/* openEuler 6.6 shrinker API compat: force embedded struct shrinker path */\n#undef NV_SHRINKER_ALLOC_PRESENT\n'
open(p,'w').write(s[:m.start()] + ins + s[m.end():])
print('patch A applied')
PY
  echo "patchA_rc=$?"
  diff -u "$NVVM.orig" "$NVVM" | head -30

  if run_installer "A"; then
    echo "方案 A 安装成功"
  else
    echo
    echo "===== 3. 方案 B 回退：struct shrinker -> typedef struct shrinker_v2 ====="
    cp -f "$NVVM.orig" "$NVVM"
    python3 - "$NVVM" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
m=re.search(r'#include "nv-reg\.h"\n', s)
assert m, 'anchor not found'
ins = m.group(0) + '\n#if defined(NV_SHRINKER_ALLOC_PRESENT)\ntypedef struct shrinker_v2 nv_shrinker_t;\n#else\ntypedef struct shrinker nv_shrinker_t;\n#endif\n'
s = s[:m.start()] + ins + s[m.end():]
s2, n = re.subn(r'\bstruct shrinker\b', 'nv_shrinker_t', s)
open(p,'w').write(s2)
print('patch B applied, replacements =', n)
PY
    echo "patchB_rc=$?"
    diff -u "$NVVM.orig" "$NVVM" | head -60
    if run_installer "B"; then
      echo "方案 B 安装成功"
    else
      echo "!! 方案 A 和方案 B 都失败，详见日志"
    fi
  fi
  echo

  echo "===== 4. 验证 ====="
  echo nvidia > /etc/modules-load.d/nvidia.conf
  modprobe nvidia 2>&1 || true
  verify
  echo
  echo "### 完成：驱动安装（补丁版）"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
