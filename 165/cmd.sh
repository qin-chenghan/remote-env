#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。第三轮 165 摸底，闭环两个问题：
#   1) devdrv_sysfs_bdf_to_devid 的真实内容/格式（宿主机 + 容器内），
#      验证现有解析器；并直接调用容器内已安装插件做只读映射验证；
#   2) 容器内已安装的 kunpeng_affinity 来源、版本、是否 editable，
#      以及 SGLang 的运行/历史配置（KUNPENG_AFFINITY_*、启动命令）。
#   不装包、不改配置、不启服务、不跑推理。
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
  echo "### script: 165 昇腾环境摸底 第三轮（只读；含容器内只读插件映射验证）"
  echo
  set -x

  echo "== A. 宿主机 devdrv 映射属性真实内容 =="
  for bdf in 0000:01:00.0 0000:02:00.0 0000:41:00.0 0000:42:00.0 \
             0000:81:00.0 0000:82:00.0 0000:c1:00.0 0000:c2:00.0; do
    d="/sys/bus/pci/devices/$bdf"
    echo "--- $bdf"
    echo "dev_id=$(cat "$d/dev_id" 2>/dev/null)"
    echo "davinci_dev_id=$(cat "$d/davinci_dev_id" 2>/dev/null)"
    echo "davinci_dev_num=$(cat "$d/davinci_dev_num" 2>/dev/null)"
    echo "devdrv_sysfs_bdf_to_devid:"
    cat "$d/devdrv_sysfs_bdf_to_devid" 2>/dev/null || echo "(read failed)"
  done

  echo
  echo "== B. 容器内：映射属性内容 + 已安装插件事实 =="
  C=sglang-serve-new
  timeout 60 docker exec "$C" bash -lc '
    set +e
    echo "-- 容器内 devdrv 映射属性（0000:c1:00.0） --"
    ls -l /sys/bus/pci/devices/0000:c1:00.0/devdrv_sysfs_bdf_to_devid 2>/dev/null
    cat /sys/bus/pci/devices/0000:c1:00.0/devdrv_sysfs_bdf_to_devid 2>/dev/null || echo "(read failed)"
    echo "-- 容器内 dev_id / davinci_dev_id --"
    for b in 0000:01:00.0 0000:41:00.0 0000:81:00.0 0000:c1:00.0; do
      echo "$b dev_id=$(cat /sys/bus/pci/devices/$b/dev_id 2>/dev/null) davinci_dev_id=$(cat /sys/bus/pci/devices/$b/davinci_dev_id 2>/dev/null)"
    done
    echo "-- kunpeng_affinity 安装信息 --"
    python3 - <<'"'"'PY'"'"'
import importlib.metadata as md
import kunpeng_affinity
print("dist version:", md.version("kunpeng-affinity"))
print("package file:", kunpeng_affinity.__file__)
dist = md.distribution("kunpeng-affinity")
print("dist location:", dist.locate_file(""))
print("dist files sample:", [str(f) for f in (dist.files or [])][:15])
try:
    import kunpeng_affinity.providers.ascend_sysfs as m
    print("ascend_sysfs file:", m.__file__)
    import inspect
    print("has snapshot_metadata in adapter:",
          "snapshot_metadata" in inspect.getsource(__import__("kunpeng_affinity.adapters.sglang_generic", fromlist=["x"])))
    src = inspect.getsource(m)
    print("has devdrv constant:", "devdrv_sysfs_bdf_to_devid" in src)
except Exception as exc:
    print("provider inspect failed:", type(exc).__name__, exc)
PY
    echo "-- 插件只读映射验证（不占 NPU，仅 sysfs） --"
    timeout 60 python3 - <<'"'"'PY'"'"'
import os, traceback
print("ASCEND_RT_VISIBLE_DEVICES =", os.environ.get("ASCEND_RT_VISIBLE_DEVICES"))
try:
    from kunpeng_affinity.providers.ascend_sysfs import AscendSysfsProvider
    p = AscendSysfsProvider()
    table = p._read_mapping()
    print("parsed BDF-to-devid table:", table)
except Exception:
    traceback.print_exc()

try:
    from kunpeng_affinity.adapters.sglang_generic import resolve_sglang_numa_node
    for i in range(8):
        try:
            print(f"gpu_id={i} numa_node={resolve_sglang_numa_node(i, provider='ascend-sysfs-pci')}")
        except Exception as exc:
            print(f"gpu_id={i} FAILED {type(exc).__name__}: {exc}")
except Exception:
    traceback.print_exc()
PY
    echo "-- 容器内进程与 SGLang 启动方式 --"
    ps -eo pid,ppid,etime,args | grep -iE "sglang|launch_server" | grep -v grep | head -10
    echo "-- 相关环境变量（当前 exec 环境） --"
    env | grep -E "KUNPENG_AFFINITY|SGLANG_|ASCEND_RT_VISIBLE" | sort
    echo "-- 容器入口 --"
    command -v sglang || true
    ls -l /sgl-workspace/sglang/python/sglang/version.py 2>/dev/null || true
  ' 2>&1 | head -260 || true

  echo
  echo "== C. 历史运行痕迹（只读） =="
  timeout 60 docker exec sglang-serve-new bash -lc '
    echo "-- 最近容器日志里的插件/启动痕迹 --"
    ls -lt /workspace 2>/dev/null | head -10
    ls -lt /model 2>/dev/null | head -20
    ls -lt /root 2>/dev/null | head -10
    find /workspace /model /root -maxdepth 2 -iname "*kunpeng*" 2>/dev/null | head -20
  ' 2>&1 | head -120 || true
  echo "-- docker logs 尾部（只读，最近 30 行） --"
  timeout 30 docker logs --tail 30 sglang-serve-new 2>&1 | tail -30 || true
  echo "-- 宿主侧 /home 下 kunpeng 相关目录 --"
  find /home -maxdepth 3 -iname "*kunpeng*" 2>/dev/null | head -30 || true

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
