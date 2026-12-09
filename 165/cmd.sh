#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（只查接口清单，不跑服务）。
#   上一步发现 aclrtSynchronizeStream 只等 5µs，说明它不是真正的设备等待点。
#   这一步枚举昇腾 ACL 里所有可能阻塞的接口，准备逐个测耗时：
#   1) libascendcl 里所有 Query / Synchronize / Wait / Get* 相关导出符号；
#   2) 头文件里这些函数的声明和参数；
#   3) 已在 165 服务上出现过的调用（从 lh-dbg 与调用栈看）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 枚举昇腾阻塞类接口（只读）"

  echo
  echo "== 1. libascendcl 里可能阻塞的符号 =="
  docker exec "$CT" bash -lc '
    L=/usr/local/Ascend/cann-9.1.0/aarch64-linux/lib64/libascendcl.so
    nm -D --defined-only "$L" 2>/dev/null \
      | grep -iE "Synchronize|StreamWait|EventWait|DeviceWait|Query|GetStream|GetEvent|Wait" \
      | awk "{print \$3}" | sort -u | head -40' 2>&1

  echo
  echo "== 2. 头文件里的声明（同步/等待相关）=="
  docker exec "$CT" bash -lc '
    H=/usr/local/Ascend/cann-9.1.0/aarch64-linux/include/acl/acl_rt.h
    grep -nE "^ACL_FUNC_VISIBILITY .*(Synchronize|Wait|Query)" "$H" | head -25' 2>&1

  echo
  echo "== 3. torch_npu 里的同步封装 =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import torch_npu,os;print(os.path.dirname(torch_npu.__file__))" 2>/dev/null)
    echo "torch_npu: $SP"
    grep -rn "def synchronize\|aclrtSynchronize\|SynchronizeStream" "$SP" 2>/dev/null | head -15' 2>&1

  echo
  echo "== 4. vllm_ascend 里调用同步的地方 =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>/dev/null)
    grep -rn "synchronize\|Synchronize" "$SP" 2>/dev/null | grep -v "\.pyc" | head -15' 2>&1

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
