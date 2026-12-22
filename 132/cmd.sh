#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。132 探测：硬件 + 个人目录/代理 + 参考容器 cpu_moe 与 run_cpu_moe.sh。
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
  echo "### script: 132 首次硬件信息探测（只读）"
  echo

  echo "== 0. 基本系统 =="
  uname -a
  (cat /etc/os-release 2>/dev/null | head -8) || true
  echo "nproc=$(nproc 2>/dev/null || echo unknown)"
  echo "whoami=$(whoami) uid=$(id -u)"
  echo "sudo_nopass=$( (sudo -n true 2>/dev/null && echo yes) || echo no )"
  echo "uptime=$(uptime 2>/dev/null || true)"

  echo
  echo "== 1. CPU =="
  (lscpu 2>/dev/null || cat /proc/cpuinfo | head -40) || true
  echo "-- 拓扑 (CPU,NODE,CORE,SOCKET) --"
  (lscpu -e=CPU,NODE,CORE,SOCKET 2>/dev/null | head -20) || true

  echo
  echo "== 2. 内存 =="
  (free -h 2>/dev/null || true)
  (cat /proc/meminfo 2>/dev/null | head -6) || true

  echo
  echo "== 3. NUMA =="
  (numactl --hardware 2>/dev/null || echo "numactl 不可用") || true
  (ls /sys/devices/system/node/ 2>/dev/null || true)

  echo
  echo "== 4. 磁盘 =="
  timeout 5 df -hT 2>/dev/null | head -20 || echo "(df 超时或不可用)"
  timeout 5 lsblk -d -o NAME,SIZE,TYPE,MODEL 2>/dev/null | head -20 || echo "(lsblk 超时或不可用)"

  echo
  echo "== 5. PCIe / GPU =="
  (timeout 5 lspci 2>/dev/null | grep -Ei 'vga|3d|display|accel|nvidia|ascend|npu|iluvatar|metax|hygon|amd' || echo "(lspci 无匹配或不可用)") || true
  echo "-- nvidia-smi --"
  (timeout 5 nvidia-smi 2>&1 | head -20) || true
  echo "-- npu-smi --"
  (timeout 5 npu-smi info 2>&1 | head -30) || true
  echo "-- ixsmi --"
  IXSMI="$(command -v ixsmi 2>/dev/null || echo /usr/local/corex/bin/ixsmi)"
  if [[ -x "$IXSMI" ]]; then timeout 5 "$IXSMI" --query-gpu=index,name,memory.total,memory.used --format=csv,noheader,nounits 2>&1 | head -20; else echo "ixsmi 不可用"; fi
  echo "-- /dev 设备节点 --"
  (ls /dev 2>/dev/null | grep -Ei 'nvidia|davinci|npu|accel|kfd|dri|ix' | head -30) || true

  echo
  echo "== 6. 容器 / 运行时 =="
  (command -v docker >/dev/null 2>&1 && timeout 5 docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -20 || echo "docker 不可用或无权") || true
  (command -v podman >/dev/null 2>&1 && timeout 5 podman ps -a 2>&1 | head -10 || true)
  (cat /proc/1/cgroup 2>/dev/null | head -5) || true
  (ls /.dockerenv 2>/dev/null && echo "in docker container") || true

  echo
  echo "== 7. 关键工具是否存在 =="
  for t in gcc g++ cmake python3 pip docker numactl hwloc-info nvidia-smi npu-smi ixsmi git; do
    printf '%-14s %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo '-')"
  done

  echo
  echo "== 8. 个人根目录 /home/qch 与代理（只读） =="
  ls -la /home/qch 2>/dev/null | head -30 || echo "(/home/qch 不存在或不可读)"
  echo "-- /home/qch/env --"
  ls -la /home/qch/env 2>/dev/null | head -20 || echo "(/home/qch/env 不存在)"
  if [[ -f /home/qch/env/set_proxy.sh ]]; then
    echo "-- set_proxy.sh 内容（脱敏：仅打印变量名与地址行，不打印口令） --"
    grep -Ev 'PASS|passwd|password|TOKEN|token|SECRET|secret' /home/qch/env/set_proxy.sh 2>/dev/null | head -40 || true
  else
    echo "(/home/qch/env/set_proxy.sh 不存在)"
  fi
  echo "-- 挂载点空间 --"
  for p in / /home /home/qch /data; do
    timeout 5 df -h "$p" 2>/dev/null | tail -1 || echo "$p: (df 超时)"
  done

  echo
  echo "== 9. 参考容器 cpu_moe 与启动脚本（只读） =="
  if command -v docker >/dev/null 2>&1 && timeout 5 docker inspect cpu_moe >/dev/null 2>&1; then
    echo "-- image / status / privileged / ipc / shm --"
    docker inspect cpu_moe --format 'image={{.Config.Image}} status={{.State.Status}} privileged={{.HostConfig.Privileged}} ipc={{.HostConfig.IpcMode}} shm={{.HostConfig.ShmSize}} runtime={{.HostConfig.Runtime}}' 2>&1
    echo "-- devices --"
    docker inspect cpu_moe --format '{{range .HostConfig.Devices}}{{.PathOnHost}}:{{.PathInContainer}} {{end}}' 2>&1 | tr ' ' '\n' | sed '/^$/d' | head -20
    echo "-- binds --"
    docker inspect cpu_moe --format '{{range .HostConfig.Binds}}{{.}} {{end}}' 2>&1 | tr ' ' '\n' | sed '/^$/d' | head -30
    echo "-- mounts (source -> destination) --"
    docker inspect cpu_moe --format '{{range .Mounts}}{{.Source}} -> {{.Destination}} ({{.Type}}) {{end}}' 2>&1 | tr ' ' '\n' | sed '/^$/d' | head -30
    echo "-- env --"
    docker inspect cpu_moe --format '{{range .Config.Env}}{{.}} {{end}}' 2>&1 | tr ' ' '\n' | sed '/^$/d' | grep -Ev 'PASS|passwd|password|TOKEN|token|SECRET|secret' | head -40
    echo "-- cmd --"
    docker inspect cpu_moe --format '{{json .Config.Cmd}} {{json .Config.Entrypoint}}' 2>&1 | head -5
    echo "-- running processes (top 15) --"
    timeout 5 docker top cpu_moe 2>&1 | head -15 || true
  else
    echo "(容器 cpu_moe 不存在或 docker 不可用)"
  fi
  echo "-- /data/l00955465/cpu_moe 目录 --"
  ls -la /data/l00955465/cpu_moe 2>/dev/null | head -40 || echo "(目录不存在或不可读)"
  if [[ -f /data/l00955465/cpu_moe/run_cpu_moe.sh ]]; then
    echo "-- run_cpu_moe.sh 全文（1-500 行，脱敏） --"
    grep -Ev 'PASS|passwd|password|TOKEN|token|SECRET|secret' /data/l00955465/cpu_moe/run_cpu_moe.sh 2>/dev/null | head -500 || true
  else
    echo "(run_cpu_moe.sh 不存在)"
  fi

  echo
  echo "== 10. 源码版本 / 构建产物 / 模型目录（只读） =="
  for d in /data/l00955465/cpu_moe/vllm-ascend /data/l00955465/cpu_moe/cpu_moe_compute; do
    echo "-- $d --"
    if [[ -d "$d" ]]; then
      git -C "$d" log --oneline -3 2>&1 | head -5
      git -C "$d" branch --show-current 2>&1 | head -2
      git -C "$d" status --porcelain 2>&1 | head -10
    else
      echo "(不存在)"
    fi
  done
  echo "-- work 目录 --"
  ls -la /data/l00955465/cpu_moe/work 2>/dev/null | head -20 || echo "(不存在)"
  ls -la /data/l00955465/cpu_moe/work/native-current-v2 2>/dev/null | head -20 || true
  ls -la /data/l00955465/cpu_moe/work/native-current-v2/backend/package 2>/dev/null | head -20 || true
  ls -la /data/l00955465/cpu_moe/work/native-current-v2/lrc 2>/dev/null | head -20 || true
  echo "-- 模型目录 --"
  ls -ld /data/codex-models/DeepSeek-V4-Flash-0731 2>/dev/null || echo "(模型目录不存在)"
  ls -la /data/codex-models/DeepSeek-V4-Flash-0731 2>/dev/null | head -15 || true

  echo
  echo "== 11. 容器 cpu_moe 内软件版本（只读，docker exec） =="
  if command -v docker >/dev/null 2>&1 && timeout 5 docker inspect cpu_moe >/dev/null 2>&1; then
    timeout 20 docker exec cpu_moe bash -lc '
      echo "python=$(command -v python3) $(python3 -V 2>&1)"
      python3 - <<"PY"
import importlib.util
for m in ("torch", "torch_npu", "vllm", "vllm_ascend", "cpu_moe_compute", "acl"):
    s = importlib.util.find_spec(m)
    print(f"{m}: {s.origin if s else None}")
PY
      for t in gcc g++ cmake numactl hwloc-info python3 pip; do
        printf "%-12s %s\n" "$t" "$(command -v "$t" 2>/dev/null || echo "-")"
      done
      echo "-- cpu_moe_compute 安装位置 --"
      python3 -c "import cpu_moe_compute,sys; print(cpu_moe_compute.__file__)" 2>&1 | head -3 || true
    ' 2>&1 | head -40 || echo "(docker exec 失败)"
  else
    echo "(容器 cpu_moe 不存在)"
  fi

  echo
  echo "### 完成：132 硬件探测（只读）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
