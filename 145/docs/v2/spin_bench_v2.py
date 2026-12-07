#!/usr/bin/env python3
"""Micro-benchmark v2: vLLM shm_broadcast read-side spin loop — V1 (current
container state, hotspot-opt 20261202) vs V2 (hotspot-opt-v2 20261204,
call-mechanism inlining).

Evidence from the case35 (contiguous_elementwise_slp) PC reverse mapping:
the spin loop's machine-code cost is dominated by the CPython CALL machinery
itself — _PyFrame_ClearExceptCode / _PyThreadState_PopFrame (frame mgmt),
tupledealloc / meth_dealloc / func_dealloc (Py_DECREF of temporaries),
_PyTuple_FromArray / vgetargskeywords (arg packing/parsing) — for 3597
invocations of the 6 small spin-wait functions.

V1 (current): check() closure called per iteration (calls memory_fence()
inside), wait() method called per iteration (lazy timeout on busy path),
should_warn() called per iteration, memory_fence() call on the ready path.
V2 (candidate): check() body inlined (pre-bound fence, direct flag reads),
wait() busy path inlined (monotonic compare + direct sched_yield),
should_warn()/shutting_down moved to the idle path only, ready path uses
hoisted flag index + pre-bound fence.

Writer cadence model: block becomes ready every K-th failed spin.
"""
import sys, time, threading, os
from multiprocessing import shared_memory

N = int(sys.argv[1]) if len(sys.argv) > 1 else 50000
K = int(sys.argv[2]) if len(sys.argv) > 2 else 16
LOOPS = 3

try:
    shm = shared_memory.SharedMemory(create=True, size=64)
except FileExistsError:
    shm = shared_memory.SharedMemory(size=64)
buf = shm.buf
buf[0] = 1   # written_flag
buf[1] = 0   # read_flag (0 = ready to read)

# ---- common primitives (as in the patched container module) ----
_memory_fence_lock = threading.Lock()
_fence_acquire = _memory_fence_lock.acquire
_fence_release = _memory_fence_lock.release
USE_SCHED_YIELD = (sys.version_info[:3] >= (3, 11, 1)) or (
    sys.version_info[:2] == (3, 10) and sys.version_info[2] >= 8)
sched_yield_opt = os.sched_yield if USE_SCHED_YIELD else (lambda: time.sleep(0))

class ReadTimeout:
    """Original ReadTimeoutWithWarnings semantics (vLLM_RINGBUFFER_WARNING_INTERVAL=1)."""
    __slots__ = ('started', 'deadline', 'warning_wait_time_ms', '_should_warn',
                 'n_warning', 'timeout')
    def __init__(self, timeout=3600.0, should_warn=True):
        self.started = time.monotonic()
        self.deadline = self.started + timeout
        self.warning_wait_time_ms = 1000 if should_warn else None
        self._should_warn = should_warn
        self.n_warning = 1
        self.timeout = timeout
    def timeout_ms(self):
        warning_wait_time = self.warning_wait_time_ms
        if self.timeout is None:
            return warning_wait_time
        time_left_ms = int((self.deadline - time.monotonic()) * 1000)
        if time_left_ms <= 0:
            raise TimeoutError
        if warning_wait_time and warning_wait_time < time_left_ms:
            return warning_wait_time
        return time_left_ms
    def should_warn(self):
        if self._should_warn:
            elapsed = time.monotonic() - self.started
            if elapsed >= 1 * self.n_warning:
                self.n_warning += 1
                return True
        return False

class SpinCond:
    __slots__ = ('last_read', 'busy_loop_s')
    def __init__(self, busy_loop_s=1.0):
        self.last_read = time.monotonic()
        self.busy_loop_s = busy_loop_s
    def record_read(self):
        self.last_read = time.monotonic()
    def wait(self, timeout_ms=None, read_timeout=None):
        """Current container wait() (lazy timeout on idle path)."""
        current_time = time.monotonic()
        if current_time <= self.last_read + self.busy_loop_s:
            sched_yield_opt()
        else:
            if timeout_ms is None and read_timeout is not None:
                timeout_ms = read_timeout.timeout_ms()
            # poller path elided: not taken within the busy window

def memory_fence():
    _fence_acquire()
    _fence_release()

# ================================================================ V1 (current)
def run_v1(metadata_buffer, flag_idx, iterations, k):
    spin = SpinCond()
    read_timeout = ReadTimeout()
    spin.wait(read_timeout=read_timeout)  # warm the loop
    # v1 state: closure hoisted OUT of the loop (created once per with-block),
    # but still CALLED per iteration.
    def check():
        memory_fence()
        read_flag = metadata_buffer[flag_idx]
        written_flag = metadata_buffer[0]
        return not (not written_flag or read_flag)

    n = 0
    budget = 0
    while True:
        while True:
            if not check():
                budget -= 1
                if budget <= 0:
                    metadata_buffer[1] = 0
                    budget = k
                spin.wait(read_timeout=read_timeout)
                if read_timeout.should_warn():
                    pass
                continue
            metadata_buffer[flag_idx] = 1
            memory_fence()
            spin.record_read()
            n += 1
            break
        if n >= iterations:
            return n

# ================================================================ V2 (inlined)
def run_v2(metadata_buffer, flag_idx, iterations, k):
    spin = SpinCond()
    read_timeout = ReadTimeout()
    spin.wait(read_timeout=read_timeout)
    n = 0
    budget = 0
    while True:
        while True:
            # ---- inlined check() ----
            _fence_acquire(); _fence_release()
            if metadata_buffer[flag_idx] or not metadata_buffer[0]:
                budget -= 1
                if budget <= 0:
                    metadata_buffer[1] = 0
                    budget = k
                # ---- inlined busy wait ----
                if time.monotonic() <= spin.last_read + spin.busy_loop_s:
                    sched_yield_opt()
                else:
                    spin.wait(read_timeout=read_timeout)
                    if read_timeout.should_warn():
                        pass
                continue
            # ---- ready path ----
            metadata_buffer[flag_idx] = 1
            _fence_acquire(); _fence_release()
            spin.record_read()
            n += 1
            break
        if n >= iterations:
            return n

def bench(fn, buf, n, label):
    best = None
    for _ in range(LOOPS):
        t0 = time.perf_counter()
        fn(buf, 1, n, K)
        dt = time.perf_counter() - t0
        best = dt if best is None or dt < best else best
    per = best / n * 1e6
    print(f'{label:>4}: {per:8.3f} us/read (best of {LOOPS}, n={n}, {best:.3f}s)')
    return per

if __name__ == '__main__':
    print(f'python {sys.version.split()[0]} | N={N} K={K} (1 ready per {K} spins)')
    run_v1(buf, 1, 300, K); run_v2(buf, 1, 300, K)
    t1 = bench(run_v1, buf, N, 'V1')
    t2 = bench(run_v2, buf, N, 'V2')
    print(f'V2/V1 speedup = {t1 / t2:.2f}x (saved {t1 - t2:.3f} us/read)')
    shm.close(); shm.unlink()
