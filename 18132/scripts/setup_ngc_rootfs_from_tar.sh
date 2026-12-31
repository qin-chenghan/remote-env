#!/usr/bin/env bash
# 18132: 从 Mac 传来的 tar（NGC arm64 TF 层）解出 → 拼 rootfs（处理 whiteout）
#   输入: /home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar
#   输出: /home/qch/ngc_tf/25.02-tf2-py3/{layers,manifest.json,layer_order.json,rootfs}
set -uo pipefail

TAR=/home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar
if [[ ! -s "$TAR" ]]; then
  # 兼容传输工具加后缀（.tar1/.tar.part 等）：取同名前缀的最大文件
  ALT=$(ls -S /home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar* 2>/dev/null | head -1)
  [[ -n "$ALT" ]] && { echo "use alternate: $ALT"; TAR="$ALT"; }
fi
DEST=/home/qch/ngc_tf/25.02-tf2-py3
mkdir -p "$DEST/layers"

echo "### setup_ngc_rootfs $(date -u +%FT%TZ)"
[[ -s "$TAR" ]] || { echo "!! tar 不存在: $TAR"; exit 10; }
ls -la "$TAR"

# 停掉旧的 fetch 任务
for p in $(pgrep -f 'fetch_ngc_tf|fetch_mac' 2>/dev/null); do echo "kill old $p"; kill "$p" 2>/dev/null || true; done

# 解 tar 到 layers/（tar 里是平铺的 manifest.json + *.tar.gz）
echo "-- 解 tar --"
tar -xf "$TAR" -C "$DEST/layers" || { echo "!! 解包失败"; exit 11; }
# 把 manifest 移到 DEST 顶层（如果解到 layers 里）
for f in manifest.json layer_order.json; do
  [[ -f "$DEST/layers/$f" ]] && mv -f "$DEST/layers/$f" "$DEST/$f"
done
echo "layers: $(ls "$DEST/layers"/*.tar.gz 2>/dev/null | wc -l), $(du -sh "$DEST/layers" 2>/dev/null | cut -f1)"
echo

echo "-- 校验所有层 size 与 manifest 一致 --"
python3 - "$DEST" <<'PY'
import json,os,sys
d=json.load(open(os.path.join(sys.argv[1],'manifest.json')))
lay=os.path.join(sys.argv[1],'layers')
bad=[]
for i,l in enumerate(d['layers']):
    f=os.path.join(lay, f"{i:02d}_{l['digest'].split(':')[1][:16]}.tar.gz")
    sz=os.path.getsize(f) if os.path.exists(f) else -1
    if sz!=l['size']: bad.append((i,sz,l['size']))
print("bad layers:", bad[:5], "count", len(bad))
sys.exit(1 if bad else 0)
PY
[[ $? -eq 0 ]] || { echo "!! 层大小不匹配"; exit 12; }
echo

echo "-- 拼 rootfs（按 layer_order，处理 whiteout）--"
ROOTFS="$DEST/rootfs"
rm -rf "$ROOTFS"; mkdir -p "$ROOTFS"
python3 - "$DEST" "$ROOTFS" <<'PY'
import json, os, sys, tarfile, shutil
dest, rootfs = sys.argv[1], sys.argv[2]
order = json.load(open(os.path.join(dest, 'layer_order.json')))
laydir = os.path.join(dest, 'layers')
for idx, name in enumerate(order):
    path = os.path.join(laydir, name)
    print(f"[{idx:02d}] {name}", flush=True)
    with tarfile.open(path, 'r:*') as tf:
        members = tf.getmembers()
        for m in members:
            base = os.path.basename(m.name)
            if base == '.wh..wh..opq':
                d = os.path.join(rootfs, os.path.dirname(m.name))
                if os.path.isdir(d):
                    for c in os.listdir(d):
                        p = os.path.join(d, c)
                        if os.path.isdir(p) and not os.path.islink(p): shutil.rmtree(p)
                        else: os.unlink(p)
            elif base.startswith('.wh.'):
                tgt = os.path.join(rootfs, os.path.dirname(m.name), base[4:])
                if os.path.lexists(tgt):
                    if os.path.isdir(tgt) and not os.path.islink(tgt): shutil.rmtree(tgt)
                    else: os.unlink(tgt)
        keep = [m for m in members if not os.path.basename(m.name).startswith('.wh.')]
        tf.extractall(rootfs, members=keep, numeric_owner=True, filter='fully_trusted')
print("rootfs ok")
PY
echo "assemble_rc=$?"
du -sh "$ROOTFS" 2>/dev/null
ls "$ROOTFS" | head -20
echo "-- rootfs 里 python/tf --"
ls "$ROOTFS/usr/local/bin/python3"* 2>/dev/null | head -3
ls -d "$ROOTFS/usr/local/lib/python3."* 2>/dev/null | head -3
echo
date -u +%FT%TZ > "$DEST/ROOTFS_READY"
echo "### setup_ngc_rootfs done"
