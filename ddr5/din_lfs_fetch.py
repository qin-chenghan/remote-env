#!/usr/bin/env python3
"""从 GitCode LFS 分卷下载 din_mmoe SavedModel，逐片 sha256 校验后拼接解压。"""
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

BATCH_URL = (
    "https://gitcode.com/codesheepchen/din_mmoe.git/info/lfs/objects/batch"
)
DEST = pathlib.Path(os.environ.get("DEST", "/home/model/ts/din_mmoe"))
PARTS = DEST / "parts"
MANIFEST_PATH = pathlib.Path(os.environ.get("MANIFEST", "/tmp/din_manifest.json"))
MANIFEST_URL = (
    "https://raw.gitcode.com/codesheepchen/din_mmoe/blobs/"
    "c745dee1a634a7aef252caa700cbb21241ee6a56/atomgit_split_manifest.json"
)
UA = {"User-Agent": "din-fetch"}


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def load_manifest():
    if not MANIFEST_PATH.exists():
        req = urllib.request.Request(MANIFEST_URL, headers=UA)
        with urllib.request.urlopen(req, timeout=60) as r:
            MANIFEST_PATH.write_bytes(r.read())
    return json.loads(MANIFEST_PATH.read_text())


def batch(objs):
    body = json.dumps(
        {
            "operation": "download",
            "transfers": ["basic"],
            "objects": objs,
            "hash_algo": "sha256",
        }
    ).encode()
    req = urllib.request.Request(
        BATCH_URL,
        data=body,
        headers={
            "Accept": "application/vnd.git-lfs+json",
            "Content-Type": "application/vnd.git-lfs+json",
            **UA,
        },
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        resp = json.loads(r.read().decode())
    hrefs = {}
    for o in resp.get("objects", []):
        actions = o.get("actions") or {}
        dl = actions.get("download") or {}
        if dl.get("href"):
            hrefs[o["oid"]] = dl["href"]
        else:
            log(f"no href for {o['oid'][:12]}: {o}")
    return hrefs


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch_one(part, href):
    name, size, sha = part["name"], part["size"], part["sha256"]
    out = PARTS / name
    if out.exists() and out.stat().st_size == size:
        if sha256_file(out) == sha:
            return size
        log(f"corrupt existing {name}, redownloading")
        out.unlink()
    tmp = PARTS / (name + ".part")
    for attempt in range(4):
        try:
            h = hashlib.sha256()
            req = urllib.request.Request(href, headers=UA)
            with urllib.request.urlopen(req, timeout=600) as r, open(
                tmp, "wb"
            ) as w:
                while True:
                    chunk = r.read(1 << 20)
                    if not chunk:
                        break
                    w.write(chunk)
                    h.update(chunk)
            if tmp.stat().st_size != size:
                raise ValueError(f"size {tmp.stat().st_size} != {size}")
            if h.hexdigest() != sha:
                raise ValueError("sha256 mismatch")
            os.replace(tmp, out)
            return size
        except Exception as exc:
            log(f"retry {attempt + 1} {name}: {exc}")
            time.sleep(3)
            if attempt == 1:
                # hrefs expire; ask for a fresh one
                hrefs = batch([{"oid": sha, "size": size}])
                href = hrefs.get(sha, href)
    raise SystemExit(f"failed: {name}")


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    PARTS.mkdir(parents=True, exist_ok=True)
    m = load_manifest()
    parts = sorted(m["parts"], key=lambda p: p["name"])
    total = sum(p["size"] for p in parts)
    log(f"{len(parts)} parts, {total / 2**30:.2f} GiB -> {PARTS}")

    done = 0
    for i in range(0, len(parts), 6):
        group = parts[i : i + 6]
        hrefs = batch(
            [{"oid": p["sha256"], "size": p["size"]} for p in group]
        )
        with ThreadPoolExecutor(max_workers=4) as ex:
            futs = [
                ex.submit(fetch_one, p, hrefs[p["sha256"]])
                for p in group
                if p["sha256"] in hrefs
            ]
            for f in futs:
                done += f.result()
        log(f"progress {done / total * 100:.1f}% ({done / 2**30:.2f} GiB)")

    archive = DEST / "saved_model.tar.gz"
    if not archive.exists() or archive.stat().st_size != total:
        log("concatenating parts")
        with open(archive, "wb") as w:
            for p in parts:
                with open(PARTS / p["name"], "rb") as r:
                    shutil.copyfileobj(r, w, 1 << 20)
    log(f"archive {archive} {archive.stat().st_size} bytes")

    names = subprocess.run(
        ["tar", "-tzf", str(archive)], capture_output=True, text=True
    )
    if names.returncode != 0:
        raise SystemExit(f"tar list failed: {names.stderr[:500]}")
    entries = names.stdout.splitlines()
    log(f"tar ok: {len(entries)} entries, e.g. {entries[:5]}")

    log("extracting")
    subprocess.run(
        ["tar", "-xzf", str(archive), "-C", str(DEST)], check=True
    )
    log(f"extracted: {[p.name for p in DEST.iterdir()]}")
    shutil.rmtree(PARTS)


if __name__ == "__main__":
    main()
