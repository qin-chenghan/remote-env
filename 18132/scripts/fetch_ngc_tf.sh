#!/usr/bin/env bash
# 18132: 经代理用 curl 拉 NGC arm64 tensorflow 镜像层（不走 docker），拼成 rootfs。
#   用法: TAG=25.02-tf2-py3 bash fetch_ngc_tf.sh
#   输出: /home/qch/ngc_tf/<TAG>/{rootfs,layers,manifest.json}
#   依赖: curl + python3（解析 manifest）；代理用 set_proxy.sh + proxy_ca.pem
set -uo pipefail

TAG="${TAG:-25.02-tf2-py3}"
REPO=nvidia/tensorflow
DEST="/home/qch/ngc_tf/$TAG"
mkdir -p "$DEST/layers"

source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem

echo "### fetch_ngc_tf tag=$TAG start $(date -u +%FT%TZ)"
TOKEN=$(curl -s --max-time 60 "https://nvcr.io/proxy_auth?scope=repository:$REPO:pull" | python3 -c "import json,sys; print(json.load(sys.stdin).get('token',''))")
[[ -n "$TOKEN" ]] || { echo "!! no token"; exit 10; }
AUTH=(-H "Authorization: Bearer $TOKEN")

# 1. manifest list -> arm64 digest
curl -s --max-time 60 "${AUTH[@]}" -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
  "https://nvcr.io/v2/$REPO/manifests/$TAG" -o "$DEST/manifest_list.json"
ARM=$(python3 - "$DEST/manifest_list.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for m in d.get('manifests',[]):
    if m.get('platform',{}).get('architecture')=='arm64':
        print(m['digest']); break
PY
)
echo "arm64 manifest: $ARM"
[[ -n "$ARM" ]] || { echo "!! no arm64 manifest"; exit 11; }

# 2. arm64 manifest
curl -s --max-time 60 "${AUTH[@]}" -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
  "https://nvcr.io/v2/$REPO/manifests/$ARM" -o "$DEST/manifest.json"
python3 - "$DEST/manifest.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
ls=d['layers']
print("layers:", len(ls), "total GB:", round(sum(l['size'] for l in ls)/1e9,2))
PY

# 3. 逐层下载（每层下载前刷新 token——NGC token ~10 分钟过期；断点续传；校验 size）
python3 - "$DEST" <<'PY'
import json, os, sys, subprocess, concurrent.futures as cf, time
dest = sys.argv[1]
d = json.load(open(os.path.join(dest, 'manifest.json')))
layers = d['layers']
laydir = os.path.join(dest, 'layers')
REPO = 'nvidia/tensorflow'
TOKEN_URL = f'https://nvcr.io/proxy_auth?scope=repository:{REPO}:pull'

def get_token():
    r = subprocess.run(['curl','-s','--max-time','30',TOKEN_URL], capture_output=True, text=True)
    try: return json.loads(r.stdout).get('token','')
    except Exception: return ''

def fetch(i, l):
    dig = l['digest']; size = l['size']
    f = os.path.join(laydir, f"{i:02d}_{dig.split(':')[1][:16]}.tar.gz")
    if os.path.exists(f) and os.path.getsize(f) == size:
        print(f"  [{i:02d}] cached {size/1e6:.0f}MB", flush=True); return f
    if os.path.exists(f) and os.path.getsize(f) < 4096 and os.path.getsize(f) != size:
        os.unlink(f)  # 160B UNAUTHORIZED json
    url = f"https://nvcr.io/v2/{REPO}/blobs/{dig}"
    for attempt in range(8):
        tok = get_token()
        cmd = ["curl", "-sL", "--retry", "5", "--retry-delay", "5", "--retry-all-errors",
               "-C", "-", "-H", f"Authorization: Bearer {tok}", "-o", f, url]
        print(f"  [{i:02d}] attempt{attempt} downloading {size/1e6:.0f}MB ...", flush=True)
        subprocess.run(cmd, timeout=7200)
        sz = os.path.getsize(f) if os.path.exists(f) else 0
        if sz == size:
            print(f"  [{i:02d}] ok {sz/1e6:.0f}MB", flush=True); return f
        if 0 < sz < 4096 and os.path.exists(f):
            body = open(f,'rb').read(300)
            if b'UNAUTHORIZED' in body or b'errors' in body:
                print(f"  [{i:02d}] token expired (401 body), refresh & retry", flush=True)
                os.unlink(f); time.sleep(2); continue
        print(f"  [{i:02d}] size {sz} != {size}, retry", flush=True)
        time.sleep(3)
    raise SystemExit(f"layer {i} failed")

files = [None]*len(layers)
with cf.ThreadPoolExecutor(max_workers=2) as ex:
    futs = {ex.submit(fetch, i, l): i for i, l in enumerate(layers)}
    for fu in cf.as_completed(futs):
        i = futs[fu]; files[i] = fu.result()
print("all layers downloaded", flush=True)
json.dump([os.path.basename(f) for f in files], open(os.path.join(dest, 'layer_order.json'), 'w'))
PY
rc=$?
[[ $rc -eq 0 ]] || { echo "!! download failed"; exit 12; }
date -u +%FT%TZ > "$DEST/DOWNLOADED"
echo "### fetch_ngc_tf done $(date -u +%FT%TZ)"
