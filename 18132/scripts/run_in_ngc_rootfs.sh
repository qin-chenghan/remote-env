#!/usr/bin/env bash
# 18132: 在 NGC TF arm64 rootfs 里 chroot 跑一条命令（挂 /dev/nvidia*、/proc、/sys、
#   宿主 libcuda.so.1 + libnvidia-ml.so.1、模型目录、脚本目录）。
#   用法: run_in_ngc_rootfs.sh "<命令字符串>"
#   注意：chroot 需要 root；不改 rootfs 本身（只读 bind + /tmp 内写）。
set -uo pipefail

ROOTFS=/home/qch/ngc_tf/25.02-tf2-py3/rootfs
MODELS=/home/qch/models
SCRIPTS=/home/qch/tools/remote-env/18132
[[ -d "$ROOTFS" ]] || { echo "!! rootfs 不存在: $ROOTFS"; exit 10; }
CMD="${1:-echo hello}"

# 宿主驱动库（NGC 镜像只有 CUDA runtime，没有 driver 层）
LIBCUDA=/usr/lib64/libcuda.so.1
LIBNVML=/usr/lib64/libnvidia-ml.so.1
[[ -e "$LIBCUDA" ]] || { echo "!! 宿主无 $LIBCUDA"; exit 11; }

# 挂载点（chroot 内需要 /proc /sys /dev）
mkdir -p "$ROOTFS"/{proc,sys,dev,home/qch/models,home/qch/scripts,tmp,dev/shm}
# 把宿主的 libcuda/libnvidia-ml 放进 rootfs 的 /usr/lib64（只做硬链接/拷贝一次，不覆盖已有）
for lib in "$LIBCUDA" "$LIBNVML" /usr/lib64/libcuda.so /usr/lib64/libnvidia-ml.so; do
  [[ -e "$lib" ]] || continue
  dst="$ROOTFS/usr/lib64/$(basename "$lib")"
  if [[ ! -e "$dst" ]]; then cp -a "$lib" "$dst"; echo "copied $lib -> $dst"; fi
done

# 设备节点：把 /dev/nvidia* 拷进 rootfs/dev（bind mount 单个文件可能因 /dev 是 devtmpfs 用 --bind）
for d in /dev/nvidia0 /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia-uvm-tools /dev/nvidia-caps; do
  [[ -e "$d" ]] || continue
  if [[ -d "$d" ]]; then
    mkdir -p "$ROOTFS$d"
    mount --bind "$d" "$ROOTFS$d" 2>/dev/null || true
  else
    touch "$ROOTFS$d" 2>/dev/null || true
    mount --bind "$d" "$ROOTFS$d" 2>/dev/null || true
  fi
done

mount --bind /proc "$ROOTFS/proc" 2>/dev/null || true
mount --bind /sys "$ROOTFS/sys" 2>/dev/null || true
mount --bind "$MODELS" "$ROOTFS/home/qch/models" 2>/dev/null || true
mount --bind "$SCRIPTS" "$ROOTFS/home/qch/scripts" 2>/dev/null || true

echo "### chroot cmd: $CMD"
# 清掉可能干扰的 env；用 rootfs 里的 python
env -i PATH=/usr/local/nvidia/bin:/usr/local/cuda/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  HOME=/root \
  chroot "$ROOTFS" /bin/bash -lc "$CMD"
rc=$?
echo "### chroot rc=$rc"
exit $rc
