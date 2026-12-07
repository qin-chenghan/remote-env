#!/usr/bin/env python3
"""从 ModelScope 匿名下载模型文件，逐个 sha256 校验，支持断点重试。"""
import hashlib
import json
import os
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(os.environ.get("MODELS_ROOT", "/home/qch/models"))
BASE = "https://modelscope.cn"
UA = {"User-Agent": "ddr5-model-fetch/1.0"}
RECORD = ROOT / "fetch_modelscope.jsonl"

SKIP_BERT = {
    "flax_model.msgpack",
    "model.onnx",
    "rust_model.pt",
    "tf_model.h5",
    "pytorch_model.bin",
}

JOBS = [
    ("Qwen/Qwen3-0.6B", "Qwen3-0.6B"),
    ("google-bert/bert-base-uncased", "bert-base-uncased"),
]


def get_json(url):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read().decode())


def list_files(repo):
    url = f"{BASE}/api/v1/models/{repo}/repo/files?Revision=master&Recursive=True"
    data = get_json(url)
    d = data.get("Data") if isinstance(data, dict) else None
    if isinstance(d, dict) and isinstance(d.get("Files"), list):
        return d["Files"]
    if isinstance(d, list):
        return d
    raise SystemExit(f"unexpected files response: {str(data)[:600]}")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def record(entry):
    RECORD.parent.mkdir(parents=True, exist_ok=True)
    with open(RECORD, "a") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


def should_skip(name, relpath):
    if name == "bert-base-uncased":
        return relpath in SKIP_BERT or relpath.startswith("coreml/")
    return False


def download(repo, relpath, dest, size, sha):
    if dest.exists() and dest.stat().st_size == size:
        if not sha or sha256_file(dest) == sha:
            print(f"skip {dest} ({size} B)", flush=True)
            record({"repo": repo, "path": relpath, "status": "skip"})
            return True
    url = f"{BASE}/models/{repo}/resolve/master/{urllib.parse.quote(relpath)}"
    tmp = dest.with_name(dest.name + ".part")
    for attempt in range(1, 5):
        try:
            req = urllib.request.Request(url, headers=UA)
            written = 0
            h = hashlib.sha256()
            t0 = last = time.time()
            dest.parent.mkdir(parents=True, exist_ok=True)
            with urllib.request.urlopen(req, timeout=120) as r, open(tmp, "wb") as w:
                while True:
                    chunk = r.read(1 << 20)
                    if not chunk:
                        break
                    w.write(chunk)
                    h.update(chunk)
                    written += len(chunk)
                    now = time.time()
                    if now - last >= 10:
                        print(
                            f"  {relpath}: {written / 2**20:.0f}/{size / 2**20:.0f} MiB",
                            flush=True,
                        )
                        last = now
            if written != size:
                raise ValueError(f"size {written} != {size}")
            if sha and h.hexdigest() != sha:
                raise ValueError("sha256 mismatch")
            os.replace(tmp, dest)
            print(f"ok {dest} ({written} B, {time.time() - t0:.0f}s)", flush=True)
            record({"repo": repo, "path": relpath, "status": "ok", "size": written})
            return True
        except Exception as exc:
            print(f"retry {attempt} {relpath}: {exc}", flush=True)
            time.sleep(3)
    record({"repo": repo, "path": relpath, "status": "fail"})
    return False


def main():
    failures = []
    for repo, name in JOBS:
        files = list_files(repo)
        blobs = [
            f
            for f in files
            if f.get("Type", "blob") == "blob"
            and not should_skip(name, f.get("Path", ""))
        ]
        total = sum(int(f.get("Size", 0)) for f in blobs)
        print(f"== {repo}: {len(blobs)} files, {total / 2**30:.2f} GiB", flush=True)
        for f in blobs:
            relpath = f["Path"]
            size = int(f.get("Size", 0))
            sha = (f.get("Sha256") or "").lower() or None
            if not download(repo, relpath, ROOT / name / relpath, size, sha):
                failures.append(f"{name}/{relpath}")
    print(f"== done: {len(failures)} failure(s)", flush=True)
    for f in failures:
        print(f"   {f}", flush=True)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
