#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。第二轮 165 摸底：
#   1) 找昇腾驱动在本机（25.5.1）上可用的 BDF↔device-id 映射来源
#      （第一轮确认 devdrv_sysfs_bdf_to_devid 不存在）；
#   2) 在 sglang-serve-new 容器内取 SGLang 0.5.18 / torch_npu / 插件 SPI 事实；
#   3) 记录模型/挂载与运行方式，作为 SGLang 昇腾线 E2E 基线。
#   不装包、不改配置、不起服务、不跑推理；仅 docker inspect/exec 只读命令。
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
  echo "### script: 165 昇腾环境摸底 第二轮（只读，容器内只读探测）"
  echo
  set -x

  echo "== A. 宿主机 sysfs：找 BDF 与 device-id 的映射来源 =="
  echo "-- /sys/class 下 davinci/devdrv/ascend/npu 条目 --"
  ls -1 /sys/class 2>/dev/null | grep -iE 'davinci|devdrv|ascend|npu' || true
  ls -l /sys/class/devdrv_manager /sys/class/davinci_manager 2>/dev/null || true
  echo "-- /sys/class、/sys/devices/virtual 深层查找 --"
  find /sys/class /sys/devices/virtual -maxdepth 4 \
    \( -iname '*devdrv*' -o -iname '*davinci*' \) 2>/dev/null | head -80 || true
  echo "-- /sys/module 与 /proc 中的 devdrv --"
  ls -1 /sys/module 2>/dev/null | grep -iE 'devdrv|davinci|ascend' || true
  ls -1 /proc 2>/dev/null | grep -iE 'devdrv|davinci' || true
  echo "-- 单个 NPU PCI 设备的属性文件名 --"
  for bdf in 0000:c1:00.0 0000:01:00.0; do
    echo "--- $bdf"
    ls -1 "/sys/bus/pci/devices/$bdf/" 2>/dev/null \
      | grep -iE 'bdf|devid|dev_id|devdrv|davinci|npu|numa|cpulist|local' || true
  done
  echo "-- 每个 19e5 设备下 2 层内的可疑文件 --"
  for d in /sys/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    [ "$(cat "$d/vendor" 2>/dev/null)" = "0x19e5" ] || continue
    find "$d" -maxdepth 2 -type f 2>/dev/null \
      | grep -iE 'bdf|devid|dev_id|devdrv|davinci|npu' || true
  done
  echo "-- debugfs 下 devdrv 条目（如已挂载） --"
  ls -l /sys/kernel/debug/devdrv_manager /sys/kernel/debug/davinci 2>/dev/null || true
  echo "-- npu-smi board 信息（含 PCIe Bus Info 格式） --"
  for i in 0 4; do
    echo "--- npu-smi info -t board -i $i"
    timeout 20 npu-smi info -t board -i "$i" 2>&1 | head -40 || true
  done
  echo "-- 驱动 tools 目录 --"
  ls -1 /usr/local/Ascend/driver/tools 2>/dev/null | head -40 || true

  echo
  echo "== B. sglang-serve-new 容器事实（docker inspect 只读） =="
  C=sglang-serve-new
  docker inspect --format 'Image={{.Config.Image}}' "$C" 2>/dev/null || true
  docker inspect --format 'Cmd={{json .Config.Cmd}}' "$C" 2>/dev/null || true
  docker inspect --format 'Entrypoint={{json .Config.Entrypoint}}' "$C" 2>/dev/null || true
  docker inspect --format 'Env={{json .Config.Env}}' "$C" 2>/dev/null || true
  echo "-- Mounts --"
  docker inspect --format '{{range .Mounts}}{{.Source}} -> {{.Destination}} rw={{.RW}} type={{.Type}}{{"\n"}}{{end}}' "$C" 2>/dev/null || true
  echo "-- Devices --"
  docker inspect --format '{{json .HostConfig.Devices}}' "$C" 2>/dev/null || true
  echo "-- RestartPolicy / Privileged / Runtime --"
  docker inspect --format 'RestartPolicy={{json .HostConfig.RestartPolicy}} Privileged={{.HostConfig.Privileged}} Runtime={{.HostConfig.Runtime}}' "$C" 2>/dev/null || true

  echo "-- 容器内 Python / 包版本 / SGLang 插件 SPI --"
  timeout 120 docker exec "$C" bash -lc '
    set +e
    python3 -V
    python3 - <<'"'"'PY'"'"'
import importlib.metadata as md
for name in ("sglang","torch","torch-npu","torch_npu","transformers","regex","packaging","numpy"):
    try:
        print(f"{name}: {md.version(name)}")
    except Exception as exc:
        print(f"{name}: MISSING ({type(exc).__name__})")

import os
for k in ("ASCEND_RT_VISIBLE_DEVICES","ASCEND_VISIBLE_DEVICES","SGLANG_SET_CPU_AFFINITY"):
    print(f"env {k}={os.environ.get(k)!r}")

try:
    import sglang
    print("sglang.__file__:", getattr(sglang, "__file__", None))
    print("sglang.__version__:", getattr(sglang, "__version__", None))
except Exception as exc:
    print("sglang import failed:", type(exc).__name__, exc)

try:
    import sglang.srt.plugins as p
    print("sglang.srt.plugins.__file__:", getattr(p, "__file__", None))
    import inspect
    src = inspect.getsource(p)
    print("---- sglang/srt/plugins/__init__.py (head) ----")
    print("\n".join(src.splitlines()[:160]))
    print("---- end plugins/__init__.py ----")
except Exception as exc:
    print("sglang.srt.plugins import failed:", type(exc).__name__, exc)

try:
    from sglang.srt.utils import numa_utils
    print("numa_utils.__file__:", getattr(numa_utils, "__file__", None))
    import inspect
    try:
        print("get_numa_node_if_available signature:",
              inspect.signature(numa_utils.get_numa_node_if_available))
    except Exception as exc:
        print("signature read failed:", type(exc).__name__, exc)
    try:
        print("---- get_numa_node_if_available source ----")
        print(inspect.getsource(numa_utils.get_numa_node_if_available))
        print("---- end ----")
    except Exception as exc:
        print("source read failed:", type(exc).__name__, exc)
    print("_can_set_mempolicy present:", callable(getattr(numa_utils, "_can_set_mempolicy", None)))
except Exception as exc:
    print("numa_utils import failed:", type(exc).__name__, exc)

try:
    eps = md.entry_points()
    try:
        group = list(eps.select(group="sglang.srt.plugins"))
    except AttributeError:
        group = list(eps.get("sglang.srt.plugins", []))
    print("entry_points[sglang.srt.plugins]:", group)
    print("all groups count:", len(list(eps.groups)))
except Exception as exc:
    print("entry_points read failed:", type(exc).__name__, exc)

try:
    import torch
    print("torch.__version__:", torch.__version__)
    print("torch.cuda.device_count:", torch.cuda.device_count())
    try:
        import torch_npu
        print("torch_npu.__version__:", getattr(torch_npu, "__version__", None))
        print("torch.npu.device_count:", torch.npu.device_count())
    except Exception as exc:
        print("torch_npu import failed:", type(exc).__name__, exc)
except Exception as exc:
    print("torch import failed:", type(exc).__name__, exc)
PY
    echo "-- 容器内 npu-smi / 驱动 / toolkit --"
    command -v npu-smi || true
    ls -l /usr/local/sbin/npu-smi /usr/local/Ascend/driver/tools/npu-smi 2>/dev/null || true
    cat /usr/local/Ascend/ascend-toolkit/latest/version.cfg 2>/dev/null | head -5 || true
    echo "-- 容器内 sysfs 映射文件是否可见 --"
    find /sys/bus/pci/devices -maxdepth 2 -name devdrv_sysfs_bdf_to_devid 2>/dev/null | head -5 || true
    ls -1 /sys/bus/pci/devices 2>/dev/null | head -5 || true
    echo "-- 容器内 PCI 19e5 设备可见性（只列 BDF 与 numa_node） --"
    for d in /sys/bus/pci/devices/*; do
      [ -r "$d/vendor" ] || continue
      [ "$(cat "$d/vendor" 2>/dev/null)" = "0x19e5" ] || continue
      echo "$(basename "$d") numa_node=$(cat "$d/numa_node" 2>/dev/null)"
    done
  ' 2>&1 | head -400 || true

  echo
  echo "== C. 模型与运行方式线索（只读） =="
  docker inspect --format '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' sglang-serve-new 2>/dev/null || true
  echo "-- 常见模型目录 --"
  ls -1 /home/models /models /data/models 2>/dev/null | head -40 || true
  echo "-- 容器启动脚本/工作目录 --"
  docker inspect --format 'WorkingDir={{.Config.WorkingDir}}' sglang-serve-new 2>/dev/null || true
  docker inspect --format '{{json .Config.Labels}}' sglang-serve-new 2>/dev/null || true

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
