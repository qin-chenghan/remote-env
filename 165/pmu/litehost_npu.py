"""在昇腾上给 vLLM 的每步 execute_model 卡一个测量窗口，对齐天数的 litehost 口径。

天数那边靠覆盖 annotate_profile；昇腾的 NPUWorker 重写了 execute_model、不走那个钩子，
所以这里覆盖 execute_model 本身，把它整体包进 litehost_begin/end。

窗口内 litehost 会把落在 aclrtSynchronize* 里的时间累加为 S，
窗口总时长减去 S 就是 H，与天数同一套口径。

启用：--worker-cls litehost_npu.LightHostNPUWorker，且 LD_PRELOAD 指向昇腾版 liblitehost.so。
统计范围：scheduled tokens > 0 的步（prefill 和 decode 都含）；
          预热步由调度层另行排除，这里不做区分。
"""
import ctypes
import json
import os
import time
from contextlib import contextmanager
from pathlib import Path

from vllm_ascend.worker.worker import NPUWorker

# 与 litehost.c 的 result_t 字段顺序一致
_FIELDS = [
    "start_ns", "end_ns", "thread_cpu_ns", "sync_ns",
    "stream_sync_ns", "event_sync_ns", "other_sync_ns",
    "sync_calls", "stream_sync_calls", "event_sync_calls",
    "other_sync_calls", "graph_launch_calls",
]


class _Result(ctypes.Structure):
    _fields_ = [(k, ctypes.c_uint64) for k in _FIELDS]


class LightHostNPUWorker(NPUWorker):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        prof = getattr(self, "profiler", None)
        if prof is not None and type(prof).__name__ != "NoneType":
            raise RuntimeError(f"litehost 测量要求关闭 Torch Profiler（当前 {type(prof).__name__}）")
        # LD_PRELOAD 进来的那份库，符号在主程序空间
        self._lib = ctypes.PyDLL(None)
        self._lib.litehost_abi_version.restype = ctypes.c_int
        self._lib.litehost_build_version.restype = ctypes.c_char_p
        self._lib.litehost_begin.argtypes = []
        self._lib.litehost_begin.restype = ctypes.c_int
        self._lib.litehost_end.argtypes = [ctypes.POINTER(_Result)]
        self._lib.litehost_end.restype = ctypes.c_int
        abi = self._lib.litehost_abi_version()
        ver = self._lib.litehost_build_version().decode()
        if abi != 1:
            raise RuntimeError(f"liblitehost ABI 不匹配: {abi}")
        self._lh_out = os.environ.get("LITEHOST_OUT")
        self._lh_fh = None
        self._lh_rank = getattr(self, "rank", -1)
        self._lh_iter = 0
        print(f"[litehost] rank={self._lh_rank} pid={os.getpid()} ready abi={abi} version={ver}",
              flush=True)

    def _writer(self):
        if self._lh_fh is None and self._lh_out:
            Path(self._lh_out).parent.mkdir(parents=True, exist_ok=True)
            self._lh_fh = open(self._lh_out, "a", buffering=1)
        return self._lh_fh

    def shutdown(self):
        if self._lh_fh:
            self._lh_fh.close()
            self._lh_fh = None
        try:
            super().shutdown()
        except AttributeError:
            pass

    def execute_model(self, scheduler_output):
        # 只有真正干活的步才开窗口；空转/收尾步的开销不属于任何一次执行
        measured = scheduler_output.total_num_scheduled_tokens > 0
        started = False
        if measured:
            started = self._lib.litehost_begin() == 0
        try:
            return super().execute_model(scheduler_output)
        finally:
            if started:
                r = _Result()
                if self._lib.litehost_end(ctypes.byref(r)) == 0:
                    self._lh_iter += 1
                    fh = self._writer()
                    if fh:
                        rec = {
                            "rank": self._lh_rank,
                            "iter": self._lh_iter,
                            "scheduled_tokens": scheduler_output.total_num_scheduled_tokens,
                            "wall_ns": r.end_ns - r.start_ns,
                            "sync_ns": r.sync_ns,
                            "stream_sync_ns": r.stream_sync_ns,
                            "event_sync_ns": r.event_sync_ns,
                            "other_sync_ns": r.other_sync_ns,
                            "sync_calls": r.sync_calls,
                            "stream_sync_calls": r.stream_sync_calls,
                            "event_sync_calls": r.event_sync_calls,
                        }
                        fh.write(json.dumps(rec) + "\n")
