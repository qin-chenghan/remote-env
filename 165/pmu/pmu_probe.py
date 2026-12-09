#!/usr/bin/env python3
"""在 165 上给 vLLM 的 rank0 worker 主线程打 PMU 点。

和 32 的 pmu_collect.py 等价，区别只在定位线程：165 的容器不是宿主 pid 模式，
容器内的 pid 在宿主上采不到，这里直接按进程名 VLLM::Worker_TP0 找宿主的真实 pid。

    pmu_probe.py start  --out DIR [--rank 0]
    pmu_probe.py stop   --out DIR
    pmu_probe.py report --out DIR
"""
import argparse
import ctypes
import fcntl
import json
import os
import re
import signal
import struct
import subprocess
import sys
import time
from pathlib import Path

# 0x2011 在 165(920 5250) 上不存在，加两个候选替代；全采下来，报告里分别给。
EVENTS = [0x0011, 0x0008, 0x001B, 0x2012]
EVENT_NAMES = {0x0011: "cycles", 0x0008: "retired", 0x001B: "issued", 0x2012: "fetch_latency"}
# 额外用 perf 名采的候选（raw 编码未知，用 sysfs 名字）
NAMED_EVENTS = ["stall_frontend", "stall_backend", "if_is_stall"]
WIDTH = 6

SYS_perf_event_open = {"aarch64": 241, "x86_64": 298}[os.uname().machine]
PERF_TYPE_RAW = 4
PERF_FLAG_FD_CLOEXEC = 1 << 3
PERF_IOC_ENABLE, PERF_IOC_DISABLE, PERF_IOC_RESET = 0x2400, 0x2401, 0x2403
PERF_IOC_FLAG_GROUP = 1
READ_FORMAT = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)

STATE = "pmu_state.json"
RESULT = "pmu_result.json"


class PerfEventAttr(ctypes.Structure):
    _fields_ = [("type", ctypes.c_uint32), ("size", ctypes.c_uint32),
                ("config", ctypes.c_uint64), ("sample_period", ctypes.c_uint64),
                ("sample_type", ctypes.c_uint64), ("read_format", ctypes.c_uint64),
                ("flags", ctypes.c_uint64), ("wakeup_events", ctypes.c_uint32),
                ("bp_type", ctypes.c_uint32), ("config1", ctypes.c_uint64),
                ("config2", ctypes.c_uint64)]


LIBC = ctypes.CDLL(None, use_errno=True)
LIBC.syscall.restype = ctypes.c_long


def log(msg):
    print(f"[probe] {msg}", flush=True)


def rank_pid(rank):
    """宿主上 VLLM::Worker_TP<rank> 的真实 pid。"""
    out = subprocess.run(["ps", "-eo", "pid,args"], capture_output=True, text=True).stdout
    pat = re.compile(rf"^\s*(\d+)\s+VLLM::Worker_TP{rank}\b")
    for line in out.splitlines():
        m = pat.match(line)
        if m:
            return int(m.group(1))
    raise SystemExit(f"VLLM::Worker_TP{rank} not found on host")


def open_group(tid):
    fds = []
    try:
        for i, ev in enumerate(EVENTS):
            a = PerfEventAttr()
            a.type = PERF_TYPE_RAW
            a.size = ctypes.sizeof(PerfEventAttr)
            a.config = ev
            a.read_format = READ_FORMAT
            a.flags = (1 << 0) | (1 << 2) if i == 0 else 0
            fd = LIBC.syscall(SYS_perf_event_open, ctypes.byref(a), tid, -1,
                              fds[0] if fds else -1, PERF_FLAG_FD_CLOEXEC)
            if fd < 0:
                raise OSError(ctypes.get_errno(), f"perf_event_open {hex(ev)}")
            fds.append(int(fd))
    except OSError:
        for fd in fds:
            os.close(fd)
        raise
    return fds


def read_group(fds):
    size = 24 + 16 * len(fds)
    data = os.read(fds[0], size)
    if len(data) != size:
        raise OSError(f"short read {len(data)}/{size}")
    v = struct.unpack("<QQQ" + "QQ" * len(fds), data)
    return v[1], v[2], list(v[3::2])


def _hold(fds, path, tid, pid):
    def finish(signum, frame):
        try:
            fcntl.ioctl(fds[0], PERF_IOC_DISABLE, PERF_IOC_FLAG_GROUP)
            en, run, cnt = read_group(fds)
            # 同时读进程与主线程的 CPU 时间，用于算 CPU 利用率
            def cpu_ticks(p):
                try:
                    f = open(p).read().split()
                    return int(f[13]) + int(f[14])
                except Exception:
                    return 0
            hz = os.sysconf("SC_CLK_TCK")
            proc = cpu_ticks(f"/proc/{pid}/stat")
            thr = cpu_ticks(f"/proc/{pid}/task/{tid}/stat")
            path.write_text(json.dumps({
                "enabled": en, "running": run, "counts": cnt,
                "hz": hz, "proc_ticks": proc, "thread_ticks": thr,
            }))
        except BaseException as e:
            path.with_suffix(".error").write_text(repr(e))
        finally:
            for fd in fds:
                try: os.close(fd)
                except OSError: pass
            os._exit(0)
    signal.signal(signal.SIGTERM, finish)
    signal.signal(signal.SIGINT, finish)
    while Path(f"/proc/{pid}/task/{tid}").exists():
        time.sleep(0.2)
    finish(None, None)


def start(args):
    out = Path(args.out); out.mkdir(parents=True, exist_ok=True)
    pid = rank_pid(args.rank)
    tid = pid     # 主线程 tid == pid（已由线程构成确认）
    # 记录启动时的 CPU 时间与墙钟
    def ticks(p):
        f = open(p).read().split(); return int(f[13]) + int(f[14])
    hz = os.sysconf("SC_CLK_TCK")
    base = {"wall": time.time(), "proc": ticks(f"/proc/{pid}/stat"),
            "thread": ticks(f"/proc/{pid}/task/{tid}/stat")}
    fds = open_group(tid)
    if os.fork():
        for fd in fds: os.close(fd)
        (out / "base.json").write_text(json.dumps({"pid": pid, "tid": tid, "hz": hz, "base": base}))
        log(f"counters on pid/tid {pid}; baseline cpu ticks proc={base['proc']} thread={base['thread']}")
        return
    os.setsid()
    fcntl.ioctl(fds[0], PERF_IOC_RESET, PERF_IOC_FLAG_GROUP)
    fcntl.ioctl(fds[0], PERF_IOC_ENABLE, PERF_IOC_FLAG_GROUP)
    (out / STATE).write_text(json.dumps({"pid": pid, "tid": tid, "collector_pid": os.getpid(), "enabled": True}))
    _hold(fds, out / "counts.json", tid, pid)


def stop(args):
    out = Path(args.out)
    st = json.loads((out / STATE).read_text())
    try: os.kill(st["collector_pid"], signal.SIGTERM)
    except ProcessLookupError: pass
    t0 = time.time()
    while time.time() - t0 < 20 and not (out / "counts.json").exists():
        time.sleep(0.1)
    if not (out / "counts.json").exists():
        raise SystemExit("collector did not write counts")
    # 停后补一次 CPU 时间与墙钟
    info = json.loads((out / "base.json").read_text())
    pid, tid, hz = info["pid"], info["tid"], info["hz"]
    def ticks(p):
        try:
            f = open(p).read().split(); return int(f[13]) + int(f[14])
        except Exception:
            return None
    end = {"wall": time.time(), "proc": ticks(f"/proc/{pid}/stat"),
           "thread": ticks(f"/proc/{pid}/task/{tid}/stat")}
    (out / "end.json").write_text(json.dumps(end))


def report(args):
    out = Path(args.out)
    raw = json.loads((out / "counts.json").read_text())
    info = json.loads((out / "base.json").read_text())
    end = json.loads((out / "end.json").read_text())
    c = dict(zip(EVENTS, raw["counts"]))
    cy, re_, is_ = c[0x0011], c[0x0008], c[0x001B]
    rt = re_ / (WIDTH * cy)
    bs = (is_ - re_) / (WIDTH * cy)
    hz = info["hz"]
    wall = end["wall"] - info["base"]["wall"]
    proc_cpu = ((end["proc"] - info["base"]["proc"]) / hz) if end.get("proc") else None
    thr_cpu = ((end["thread"] - info["base"]["thread"]) / hz) if end.get("thread") else None
    res = {
        "pid": info["pid"], "tid": info["tid"],
        "events": [EVENT_NAMES[e] for e in EVENTS],
        "counts": [c[e] for e in EVENTS],
        "time_enabled_ns": raw["enabled"], "time_running_ns": raw["running"],
        "multiplexed": raw["running"] < raw["enabled"],
        "wall_s": wall,
        "cpu": {
            "thread_cpu_s": thr_cpu,
            "thread_pct": (thr_cpu / wall * 100) if (thr_cpu is not None and wall) else None,
            "proc_cpu_s": proc_cpu,
            "proc_pct": (proc_cpu / wall * 100) if (proc_cpu is not None and wall) else None,
        },
        "ipc": re_ / cy,
        "topdown": {
            "retiring": rt,
            "badspec": bs,
            "backend_plus_frontend": 1 - rt - bs,   # 无 0x2011，和前两项合并
        },
        "_note": "0x2011 在 165 不存在，frontend/backend 未拆分；接线用命名事件对照后再定",
    }
    (out / RESULT).write_text(json.dumps(res, indent=2) + "\n")
    print(json.dumps(res, indent=2))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("start"); s.add_argument("--out", required=True); s.add_argument("--rank", type=int, default=0)
    for n in ("stop", "report"): sub.add_parser(n).add_argument("--out", required=True)
    a = ap.parse_args()
    {"start": start, "stop": stop, "report": report}[a.cmd](a)
    return 0


if __name__ == "__main__":
    sys.exit(main())
