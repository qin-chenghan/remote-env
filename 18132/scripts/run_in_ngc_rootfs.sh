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

LIBCUDA=/usr/lib64/libcuda.so.1
LIBNVML=/usr/lib64/libnvidia-ml.so.1
[[ -e "$LIBCUDA" ]] || { echo "!! 宿主无 $LIBCUDA"; exit 11; }

# 挂载点
mkdir -p "$ROOTFS"/{proc,sys,dev,dev/shm,dev/pts,home/qch/models,home/qch/scripts,tmp,var/run}
# 宿主驱动库（按真实文件拷贝，符号链接会失败 → 用 -L 跟随；rootfs 可能没有 /usr/lib64 → mkdir -p）
mkdir -p "$ROOTFS/usr/lib64" "$ROOTFS/usr/lib/aarch64-linux-gnu" "$ROOTFS/usr/local/nvidia/lib64"
for lib in "$LIBCUDA" "$LIBNVML" /usr/lib64/libcuda.so /usr/lib64/libnvidia-ml.so; do
  [[ -e "$lib" ]] || continue
  b="$(basename "$lib")"
  for d in "$ROOTFS/usr/lib64" "$ROOTFS/usr/lib/aarch64-linux-gnu" "$ROOTFS/usr/local/nvidia/lib64"; do
    dst="$d/$b"
    if [[ ! -s "$dst" ]]; then cp -L "$lib" "$dst" && echo "copied $lib -> $dst"; fi
  done
done
# 也放进 rootfs 的 ld 搜索路径（/usr/lib + /usr/local/nvidia/lib64 若存在）
for d in /usr/lib /usr/local/nvidia/lib64 /usr/local/cuda/lib64; do
  mkdir -p "$ROOTFS$d" 2>/dev/null || true
done

# 设备节点 bind（单个文件 bind 需要目标文件存在）
for d in /dev/nvidia0 /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia-uvm-tools; do
  [[ -e "$d" ]] || continue
  touch "$ROOTFS$d" 2>/dev/null || true
  mount --bind "$d" "$ROOTFS$d" 2>/dev/null || true
done
if [[ -d /dev/nvidia-caps ]]; then
  mkdir -p "$ROOTFS/dev/nvidia-caps"
  mount --bind /dev/nvidia-caps "$ROOTFS/dev/nvidia-caps" 2>/dev/null || true
fi
# /dev 基本节点（chroot 里 /dev 可能是空的；/dev/urandom 等 std::random_device 需要）
for n in /dev/null /dev/zero /dev/urandom /dev/random /dev/tty; do
  [[ -e "$n" ]] || continue
  touch "$ROOTFS$n" 2>/dev/null || true
  mount --bind "$n" "$ROOTFS$n" 2>/dev/null || true
done
mount --bind /proc "$ROOTFS/proc" 2>/dev/null || true
mount --bind /sys "$ROOTFS/sys" 2>/dev/null || true
mount --bind /dev/shm "$ROOTFS/dev/shm" 2>/dev/null || true
mount --bind /dev/pts "$ROOTFS/dev/pts" 2>/dev/null || true
mount --bind "$MODELS" "$ROOTFS/home/qch/models" 2>/dev/null || true
mount --bind "$SCRIPTS" "$ROOTFS/home/qch/scripts" 2>/dev/null || true

# 确认设备在 rootfs 里可见
echo "-- rootfs /dev/nvidia* --"
ls -la "$ROOTFS"/dev/nvidia* 2>/dev/null | head -6 || echo "(无)"
echo "-- rootfs /usr/lib64/libcuda* --"
ls -la "$ROOTFS"/usr/lib64/libcuda* 2>/dev/null | head -4 || echo "(无)"

echo "### chroot cmd: $CMD"
# 注意：不要用 env -i（清掉后 chroot 里 /dev/urandom 可能不可用，且需要保留 LD_LIBRARY_PATH 等）
# ldconfig 让 rootfs 的 ld.so.cache 认识新拷的库
chroot "$ROOTFS" ldconfig 2>/dev/null || true
chroot "$ROOTFS" /bin/bash -lc "export PATH=/usr/local/nvidia/bin:/usr/local/cuda/bin:\$PATH; export LD_LIBRARY_PATH=/usr/local/nvidia/lib64:/usr/local/cuda/lib64:/usr/lib64:/usr/lib/aarch64-linux-gnu:\${LD_LIBRARY_PATH:-}; $CMD"
rc=$?
echo "### chroot rc=$rc"
exit $rc
