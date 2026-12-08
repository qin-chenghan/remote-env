#!/usr/bin/env python3
"""Collect IPC and Topdown PMU counts for one vLLM worker thread.

Runs on the host and needs no external `perf` process. `start` opens one
counter group bound to the rank-0 worker main thread via perf_event_open,
then daemonizes itself and keeps the file descriptors alive. `stop` signals
that daemon, which disables the group and writes the counts.

    pmu_collect.py start  --out DIR --server-log SERVER_LOG [--rank 0]
    pmu_collect.py stop   --out DIR
    pmu_collect.py report --out DIR
"""
import argparse
import ctypes
import fcntl
import json
import os
import re
import signal
import struct
import sys
import time
from pathlib import Path

# 920B topdown group: cycles, retired, frontend-bound slots, fetch latency, issued.
EVENTS = [0x0011, 0x0008, 0x2011, 0x2012, 0x001B]
NAMES = {0x0011: "cycles", 0x0008: "retired", 0x2011: "stall_slot_frontend",
         0x2012: "fetch_latency", 0x001B: "issued"}
WIDTH = 6

SYS_perf_event_open = {"aarch64": 241, "x86_64": 298}[os.uname().machine]
PERF_TYPE_RAW = 4
PERF_FLAG_FD_CLOEXEC = 1 << 3
PERF_IOC_ENABLE, PERF_IOC_DISABLE, PERF_IOC_RESET = 0x2400, 0x2401, 0x2403
PERF_IOC_FLAG_GROUP = 1
READ_FORMAT = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)  # ENABLED | RUNNING | ID | GROUP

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


def log(msg: str) -> None:
    print(f"[pmu] {msg}", flush=True)


def rank_tid(server_log: Path, rank: int) -> int:
    """Host TID of a worker main thread, from the vLLM startup log line
    `(Worker pid=N) ... rank=R`. The worker pid is its main-thread tid."""
    pat = re.compile(r"\(Worker pid=(\d+)\).*?\brank=(\d+)\b")
    found = {}
    for line in server_log.read_text(errors="replace").splitlines():
        m = pat.search(line)
        if m:
            found.setdefault(int(m.group(2)), int(m.group(1)))
    if rank not in found:
        raise SystemExit(f"rank {rank} pid not found in {server_log}")
    tid = found[rank]
    if not Path(f"/proc/{tid}/task/{tid}").exists():
        raise SystemExit(f"tid {tid} not visible on host")
    return tid


def open_group(tid: int) -> list[int]:
    fds = []
    try:
        for i, ev in enumerate(EVENTS):
            attr = PerfEventAttr()
            attr.type = PERF_TYPE_RAW
            attr.size = ctypes.sizeof(PerfEventAttr)
            attr.config = ev
            attr.read_format = READ_FORMAT
            attr.flags = (1 << 0) | (1 << 2) if i == 0 else 0  # DISABLED | PINNED on leader
            fd = LIBC.syscall(SYS_perf_event_open, ctypes.byref(attr), tid, -1,
                              fds[0] if fds else -1, PERF_FLAG_FD_CLOEXEC)
            if fd < 0:
                raise OSError(ctypes.get_errno(), f"perf_event_open event={hex(ev)}")
            fds.append(int(fd))
    except OSError:
        for fd in fds:
            os.close(fd)
        raise
    return fds


def read_group(fds: list[int]) -> tuple[int, int, list[int]]:
    # layout: nr, time_enabled, time_running, then (value, id) per event
    size = 24 + 16 * len(fds)
    fmt = "<QQQ" + "QQ" * len(fds)
    data = os.read(fds[0], size)
    if len(data) != size:
        raise OSError(f"short read {len(data)} of {size}")
    values = struct.unpack(fmt, data)
    if values[0] != len(fds):
        raise OSError(f"unexpected group size {values[0]}")
    return values[1], values[2], list(values[3::2])


def _hold(fds: list[int], path: Path, tid: int) -> None:
    """Daemon body: keep the group enabled until told to stop, then dump counts."""
    def finish(signum, frame):
        try:
            fcntl.ioctl(fds[0], PERF_IOC_DISABLE, PERF_IOC_FLAG_GROUP)
            enabled, running, counts = read_group(fds)
            path.write_text(json.dumps({"enabled": enabled, "running": running,
                                        "counts": counts}))
        except BaseException as error:  # keep the failure visible instead of silent exit
            path.with_suffix(".error").write_text(repr(error))
        finally:
            for fd in fds:
                try:
                    os.close(fd)
                except OSError:
                    pass
            os._exit(0)
    signal.signal(signal.SIGTERM, finish)
    signal.signal(signal.SIGINT, finish)
    # If the sampled thread exits on its own, the kernel stops counting; flush what we have.
    while Path(f"/proc/{tid}/task/{tid}").exists():
        time.sleep(0.2)
    finish(None, None)


def start(args) -> None:
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    tid = rank_tid(Path(args.server_log), args.rank)
    fds = open_group(tid)
    if os.fork():
        # Parent: wait until the child confirms the group is enabled.
        for fd in fds:
            os.close(fd)
        deadline = time.time() + 10
        while time.time() < deadline and not (out / STATE).exists():
            time.sleep(0.05)
        state = json.loads((out / STATE).read_text()) if (out / STATE).exists() else {}
        if not state.get("enabled"):
            raise SystemExit("collector did not enable the group")
        log(f"counters running on tid {tid} (collector pid {state['collector_pid']})")
        return
    # Child: detach from the caller's session so the bench script's exit does not kill it.
    os.setsid()
    fcntl.ioctl(fds[0], PERF_IOC_RESET, PERF_IOC_FLAG_GROUP)
    fcntl.ioctl(fds[0], PERF_IOC_ENABLE, PERF_IOC_FLAG_GROUP)
    (out / STATE).write_text(json.dumps({"tid": tid, "collector_pid": os.getpid(),
                                         "enabled": True, "events": EVENTS}))
    _hold(fds, out / "counts.json", tid)


def stop(args) -> None:
    out = Path(args.out)
    state = json.loads((out / STATE).read_text())
    pid = state["collector_pid"]
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    deadline = time.time() + 20
    while time.time() < deadline and not (out / "counts.json").exists():
        time.sleep(0.1)
    if not (out / "counts.json").exists():
        raise SystemExit("collector did not write counts")


def report(args) -> None:
    out = Path(args.out)
    raw = json.loads((out / "counts.json").read_text())
    state = json.loads((out / STATE).read_text())
    counts = dict(zip(EVENTS, raw["counts"]))
    cycles, retired, issued = counts[0x0011], counts[0x0008], counts[0x001B]
    retiring = retired / (WIDTH * cycles)
    frontend = counts[0x2011] / (WIDTH * cycles)
    bad_spec = (issued - retired) / (WIDTH * cycles)
    result = {
        "tid": state["tid"],
        "events": [NAMES[e] for e in EVENTS],
        "counts": [counts[e] for e in EVENTS],
        "time_enabled_ns": raw["enabled"],
        "time_running_ns": raw["running"],
        "multiplexed": raw["running"] < raw["enabled"],
        "ipc": retired / cycles,
        "topdown": {
            "retiring": retiring,
            "frontend_bound": frontend,
            "bad_spec": bad_spec,
            "backend_bound": 1 - retiring - frontend - bad_spec,
            "fetch_latency_bound": counts[0x2012] / cycles,
        },
    }
    (out / RESULT).write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))


def main() -> int:
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("start")
    s.add_argument("--out", required=True)
    s.add_argument("--server-log", required=True)
    s.add_argument("--rank", type=int, default=0)
    for name in ("stop", "report"):
        sub.add_parser(name).add_argument("--out", required=True)
    args = p.parse_args()
    {"start": start, "stop": stop, "report": report}[args.cmd](args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
