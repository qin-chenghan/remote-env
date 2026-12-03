#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。摸底 165（昇腾/SGLang 验收机）的主机、NUMA、NPU、CANN、
#       Python 运行时与容器现状，为鲲鹏亲和性插件 SGLang 线准备环境事实。
#       不装包、不改配置、不启服务、不留文件（仅本目录 tmp 日志）。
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
  echo "### script: 165 昇腾环境摸底（只读）"
  echo
  set -x

  echo "== 0. 主机与系统 =="
  uname -a
  uname -m
  hostname -I 2>/dev/null || true
  whoami
  id
  uptime
  cat /etc/os-release 2>/dev/null || true
  cat /proc/cmdline 2>/dev/null || true

  echo
  echo "== 1. CPU / NUMA / 内存 =="
  lscpu 2>/dev/null || true
  nproc 2>/dev/null || true
  cat /sys/devices/system/cpu/online 2>/dev/null || true
  echo "-- node cpulist --"
  for f in /sys/devices/system/node/node[0-9]*/cpulist; do
    [ -f "$f" ] && echo "$f: $(cat "$f")"
  done
  echo "-- numactl --hardware --"
  numactl --hardware 2>/dev/null || echo "numactl 不可用"
  free -h 2>/dev/null || true
  grep -i huge /proc/meminfo 2>/dev/null || true
  echo "-- 当前 shell affinity --"
  taskset -pc $$ 2>/dev/null || true

  echo
  echo "== 2. PCIe / NPU 硬件 =="
  command -v lspci >/dev/null 2>&1 && {
    echo "-- lspci -nn（华为/昇腾相关） --"
    lspci -nn 2>/dev/null | grep -iE '19e5|huawei|ascend|d80|d50' || true
    echo "-- lspci -tv（前 60 行） --"
    lspci -tv 2>/dev/null | head -60 || true
  } || echo "lspci 不可用"
  echo "-- 昇腾 PCI 设备 sysfs（vendor=0x19e5） --"
  for d in /sys/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    vendor="$(cat "$d/vendor" 2>/dev/null)"
    [ "$vendor" = "0x19e5" ] || continue
    bdf="$(basename "$d")"
    echo "BDF=$bdf device=$(cat "$d/device" 2>/dev/null) class=$(cat "$d/class" 2>/dev/null)"
    echo "  numa_node=$(cat "$d/numa_node" 2>/dev/null) local_cpulist=$(cat "$d/local_cpulist" 2>/dev/null)"
    echo "  realpath=$(readlink -f "$d" 2>/dev/null)"
  done
  echo "-- 驱动 BDF 映射表 devdrv_sysfs_bdf_to_devid --"
  found=0
  while IFS= read -r f; do
    found=1
    echo "--- $f"
    cat "$f" 2>/dev/null || true
  done < <(find /sys/bus/pci/devices -maxdepth 2 -name devdrv_sysfs_bdf_to_devid 2>/dev/null | sort)
  [ "$found" = "0" ] && echo "(未找到 devdrv_sysfs_bdf_to_devid)"
  echo "-- 设备节点 --"
  ls -l /dev/davinci* /dev/davinci_manager /dev/devmm_svm 2>/dev/null || true

  echo
  echo "== 3. 昇腾驱动 / CANN / npu-smi =="
  echo "-- 驱动 --"
  cat /usr/local/Ascend/driver/version.info 2>/dev/null || true
  cat /etc/ascend_install.info 2>/dev/null || true
  echo "-- npu-smi 位置 --"
  command -v npu-smi 2>/dev/null || true
  ls -l /usr/local/Ascend/driver/tools/npu-smi 2>/dev/null || true
  echo "-- npu-smi info --"
  timeout 20 npu-smi info 2>&1 | head -80 || true
  echo "-- npu-smi info -t topo --"
  timeout 20 npu-smi info -t topo 2>&1 | head -80 || true
  echo "-- CANN toolkit --"
  ls -d /usr/local/Ascend/ascend-toolkit/* 2>/dev/null || true
  cat /usr/local/Ascend/ascend-toolkit/latest/version.cfg 2>/dev/null || true
  cat /usr/local/Ascend/ascend-toolkit/latest/ascend_toolkit_install.info 2>/dev/null || true

  echo
  echo "== 4. Python / SGLang / torch 运行时 =="
  command -v python3 2>/dev/null || true
  python3 -V 2>&1 || true
  timeout 120 python3 - <<'PY' 2>&1 || true
import importlib.metadata as m
for name in ("torch", "torch-npu", "torch_npu", "sglang", "vllm", "transformers", "regex", "packaging"):
    try:
        print(f"{name}: {m.version(name)}")
    except Exception as exc:
        print(f"{name}: MISSING ({type(exc).__name__})")
try:
    import torch
    print("torch.cuda.device_count:", torch.cuda.device_count())
    try:
        import torch_npu  # noqa: F401
        print("torch_npu import: ok")
    except Exception as exc:
        print("torch_npu import failed:", type(exc).__name__, exc)
    print("npu device_count:", torch.npu.device_count() if hasattr(torch, "npu") else "n/a")
except Exception as exc:
    print("torch import failed:", type(exc).__name__, exc)
PY
  echo "-- SGLang 可执行入口 --"
  command -v sglang 2>/dev/null || true
  python3 -m sglang.launch_server --help >/dev/null 2>&1 && echo "sglang.launch_server: ok" || echo "sglang.launch_server: 不可用或非 0.5.18 布局"

  echo
  echo "== 5. 容器现状 =="
  command -v docker 2>/dev/null && {
    docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>/dev/null | head -20 || true
    docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' 2>/dev/null | head -30 || true
  } || echo "docker 不可用"
  command -v crictl >/dev/null 2>&1 && crictl ps 2>/dev/null | head -10 || true

  echo
  echo "== 6. 相关环境变量 =="
  env | grep -E '^(ASCEND|SGLANG|KUNPENG|NUMA|LD_LIBRARY_PATH|PYTHONPATH)=' | sort || true

  echo
  echo "== 7. 其它 =="
  command -v git 2>/dev/null || true
  python3 -c 'import regex, packaging; print("regex/packaging: ok")' 2>&1 || true
  df -h / /home /tmp 2>/dev/null || true

  set +x
  echo
  echo "### 完成：以上均为只读探测；请 push 回本仓，结果在 $OUT 的相对路径。"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
