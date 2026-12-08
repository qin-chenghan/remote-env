#!/usr/bin/env python3
"""Download an OCI image through an HTTP proxy and write a docker-loadable tar.

Uses only the Python standard library. Registry access follows the Docker
registry v2 token flow; every blob is verified against its sha256 digest.

    image_pull.py --image quay.io/ascend/vllm-ascend:v0.23.0-openeuler \
                   --out /home/qch/images/vllm-ascend-v0.23.0-openeuler.tar --arch arm64
"""
import argparse
import hashlib
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ACCEPT = ", ".join([
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json",
])
CHUNK = 8 << 20
REGISTRY = "quay.io"


def log(msg: str) -> None:
    print(f"[pull] {msg}", flush=True)


def opener() -> urllib.request.OpenerDirector:
    proxy = {}
    for scheme in ("http", "https"):
        for key in (scheme + "_proxy", scheme.upper() + "_PROXY"):
            if os.environ.get(key):
                proxy[scheme] = os.environ[key]
                break
    log(f"proxy: http={proxy.get('http', '')} https={proxy.get('https', '')}")
    # The proxy re-signs TLS with a self-signed certificate. Content integrity does not
    # rely on TLS here: every blob is checked against the sha256 digest from the manifest.
    ctx = ssl.create_default_context()
    if os.environ.get("PULL_INSECURE_PROXY") == "1":
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        log("TLS certificate verification disabled (PULL_INSECURE_PROXY=1); sha256 digests still enforced")
    return urllib.request.build_opener(
        urllib.request.ProxyHandler(proxy), urllib.request.HTTPSHandler(context=ctx))


def get(op, url: str, headers=None, retries: int = 5) -> tuple[bytes, dict]:
    last = None
    for attempt in range(retries):
        req = urllib.request.Request(url, headers=headers or {})
        try:
            with op.open(req, timeout=60) as r:
                return r.read(), dict(r.headers)
        except urllib.error.HTTPError as e:
            if e.code in (401, 404) or attempt == retries - 1:
                raise
            last = e
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            if attempt == retries - 1:
                raise
            last = e
        time.sleep(2 * (attempt + 1))
    raise last


def get_token(op, registry: str, repo: str) -> str:
    """Anonymous pull token; mirrors without an auth endpoint (404) need no token."""
    url = f"https://{registry}/v2/auth?service={registry}&scope=repository:{repo}:pull"
    try:
        body, _ = get(op, url)
    except urllib.error.HTTPError as e:
        if e.code in (404, 405):
            log(f"registry {registry} has no auth endpoint; pulling anonymously")
            return ""
        raise
    try:
        return json.loads(body).get("token", "")
    except ValueError:
        return ""


def fetch_json(op, url: str, token: str) -> tuple[dict, str]:
    headers = {"Accept": ACCEPT}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    body, hdr = get(op, url, headers)
    return json.loads(body), hdr.get("Docker-Content-Digest", "")


def pick_manifest(op, repo: str, ref: str, arch: str, token: str) -> tuple[dict, str]:
    m, digest = fetch_json(op, f"https://{REGISTRY}/v2/{repo}/manifests/{ref}", token)
    if "manifests" in m:
        for e in m["manifests"]:
            p = e.get("platform", {})
            if p.get("architecture") == arch and p.get("os") == "linux":
                sub, d = fetch_json(op, f"https://{REGISTRY}/v2/{repo}/manifests/{e['digest']}", token)
                return sub, d or e["digest"]
        raise SystemExit(f"no {arch} manifest for {repo}:{ref}")
    return m, digest


def download_blob(op, repo: str, digest: str, dest: Path, token: str) -> None:
    if dest.exists() and dest.stat().st_size > 0 and sha256_file(dest) == digest:
        log(f"  cached {digest[7:19]}")
        return
    tmp = dest.with_suffix(".part")
    url = f"https://{REGISTRY}/v2/{repo}/blobs/{digest}"
    for attempt in range(6):
        try:
            headers = {"Authorization": f"Bearer {token}"} if token else {}
            req = urllib.request.Request(url, headers=headers)
            h = hashlib.sha256()
            done = 0
            with op.open(req, timeout=120) as r, tmp.open("wb") as f:
                total = int(r.headers.get("Content-Length") or 0)
                t0 = time.time()
                while True:
                    b = r.read(CHUNK)
                    if not b:
                        break
                    f.write(b)
                    h.update(b)
                    done += len(b)
                    if done % (256 << 20) < CHUNK:
                        rate = done / max(time.time() - t0, 1e-6) / 1e6
                        log(f"  {digest[7:19]} {done/1e9:.2f}/{total/1e9:.2f} GB  {rate:.1f} MB/s")
            if "sha256:" + h.hexdigest() != digest:
                raise ValueError(f"digest mismatch for {digest}")
            tmp.replace(dest)
            return
        except (urllib.error.URLError, TimeoutError, ConnectionError, ValueError) as e:
            log(f"  retry {attempt+1}: {type(e).__name__}: {e}")
            tmp.unlink(missing_ok=True)
            time.sleep(5 * (attempt + 1))
    raise SystemExit(f"blob failed: {digest}")


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda: f.read(8 << 20), b""):
            h.update(b)
    return "sha256:" + h.hexdigest()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", required=True, help="repo:tag, e.g. quay.io/ascend/vllm-ascend:v0.23.0-openeuler")
    ap.add_argument("--out", required=True, help="path of the tar to write")
    ap.add_argument("--arch", default="arm64")
    ap.add_argument("--registry", default="quay.io", help="registry to download from; may differ from the image name")
    ap.add_argument("--work", help="dir for downloaded blobs; default: <out>.blobs")
    args = ap.parse_args()

    global REGISTRY
    REGISTRY = args.registry
    # args.image is the name the image should carry after import (usually quay.io/<repo>:<tag>)
    host, rest = args.image.split("/", 1)
    repo, tag = rest.rsplit(":", 1)
    out = Path(args.out)
    work = Path(args.work) if args.work else out.with_suffix(".blobs")
    work.mkdir(parents=True, exist_ok=True)
    out.parent.mkdir(parents=True, exist_ok=True)

    op = opener()
    token = get_token(op, REGISTRY, repo)
    manifest, manifest_digest = pick_manifest(op, repo, tag, args.arch, token)
    cfg = manifest["config"]
    layers = manifest["layers"]
    total = sum(l["size"] for l in layers) + cfg["size"]
    log(f"{args.image} [{args.arch}] layers={len(layers)} total={total/1e9:.2f} GB")

    blobs = []
    for d in (cfg,) + tuple(layers):
        dest = work / d["digest"].split(":")[1]
        download_blob(op, repo, d["digest"], dest, token)
        blobs.append(dest)
    log("all blobs downloaded and verified")

    import gzip
    import io
    import tarfile
    tmp_out = out.with_suffix(".tar.part")
    with tarfile.open(tmp_out, "w") as tar:
        # docker load (legacy layout): manifest.json + config + one file per layer
        cfg_name = cfg["digest"].split(":")[1] + ".json"
        def add_bytes(name, data):
            ti = tarfile.TarInfo(name)
            ti.size = len(data)
            tar.addfile(ti, io.BytesIO(data))
        add_bytes(cfg_name, blobs[0].read_bytes())
        layer_paths = []
        for l, p in zip(layers, blobs[1:]):
            name = p.name + "/layer.tar"
            raw = p.read_bytes()
            if l.get("mediaType", "").endswith("gzip") or l["mediaType"] == "application/vnd.docker.image.rootfs.diff.tar.gzip":
                name = p.name + "/layer.tar"
            # store decompressed so the legacy loader is happy with any mediaType
            try:
                data = gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw
            except OSError:
                data = raw
            add_bytes(name, data)
            layer_paths.append(name)
        add_bytes("manifest.json", json.dumps([{
            "Config": cfg_name, "RepoTags": [args.image], "Layers": layer_paths}]).encode())
    tmp_out.replace(out)
    log(f"wrote {out} ({out.stat().st_size/1e9:.2f} GB)")
    print("PULL_TAR_OK", out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
