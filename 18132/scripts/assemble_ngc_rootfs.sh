#!/usr/bin/env bash
# 18132: 把 fetch_ngc_tf.sh 拉下来的层按顺序解成 rootfs（处理 whiteout）。
#   输出: /home/qch/ngc_tf/<TAG>/rootfs
set -uo pipefail

TAG="${TAG:-25.02-tf2-py3}"
DEST="/home/qch/ngc_tf/$TAG"
ROOTFS="$DEST/rootfs"

[[ -f "$DEST/DOWNLOADED" ]] || { echo "!! 层未下载完（无 DOWNLOADED）"; exit 10; }
mkdir -p "$ROOTFS"

python3 - "$DEST" "$ROOTFS" <<'PY'
import json, os, sys, tarfile, shutil
dest, rootfs = sys.argv[1], sys.argv[2]
order = json.load(open(os.path.join(dest, 'layer_order.json')))
laydir = os.path.join(dest, 'layers')
for idx, name in enumerate(order):
    path = os.path.join(laydir, name)
    print(f"[{idx:02d}] apply {name} ...", flush=True)
    with tarfile.open(path, 'r:*') as tf:
        members = tf.getmembers()
        # whiteouts first (they refer to lower layers)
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
print("rootfs assembled:", rootfs)
PY
rc=$?
[[ $rc -eq 0 ]] || { echo "!! assemble failed"; exit 11; }
du -sh "$ROOTFS"
ls "$ROOTFS" | head -20
date -u +%FT%TZ > "$DEST/ROOTFS_READY"
echo "### assemble done"
