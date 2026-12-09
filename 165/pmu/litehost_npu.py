"""在昇腾上给 vLLM 的模型执行段卡测量窗口，对齐天数的 litehost 口径。

天数那边 annotate_profile 只包住 `self.model_runner.execute_model(...)` 这一句；
这里对齐同一个边界——替换 model_runner.execute_model，窗口只覆盖模型执行本身。
log_memory_stats / dp.step / PP 等待 / profiler.step 都落在窗口之外，与天数一致。

窗口内 litehost 把落在 aclrtSynchronize*（含 WithTimeout 变体）里的时间累加为 S，
wall − S 即 H。

启用：--worker-cls litehost_npu.LightHostNPUWorker，且 LD_PRELOAD 指向昇腾版 liblitehost.so。
"""
import ctypes
import json
import os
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

        self._orig_runner_execute = None
        print(f"[litehost] rank={self._lh_rank} pid={os.getpid()} ready abi={abi} "
              f"version={ver} scope=model_runner.execute_model (deferred)", flush=True)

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

    def _install_hook(self):
        """runner 在 __init__ 之后才创建，首次执行时再装钩子。"""
        if self._orig_runner_execute is not None:
            return
        runner = getattr(self, "model_runner", None)
        if runner is None:
            return
        fn = getattr(runner, "execute_model", None)
        if fn is None or getattr(fn, "__name__", "") == "_measured_runner_execute":
            return
        self._orig_runner_execute = fn
        runner.execute_model = self._measured_runner_execute

    def execute_model(self, scheduler_output, *args, **kwargs):
        # 保留父类全部逻辑，只在进入前确保钩子已装
        self._install_hook()
        return super().execute_model(scheduler_output, *args, **kwargs)

    def _measured_runner_execute(self, scheduler_output, *args, **kwargs):
        started = self._lib.litehost_begin() == 0
        try:
            return self._orig_runner_execute(scheduler_output, *args, **kwargs)
        finally:
            if started:
                r = _Result()
                if self._lib.litehost_end(ctypes.byref(r)) == 0:
                    self._lh_iter += 1
                    fh = self._writer()
                    if fh:
                        fh.write(json.dumps({
                            "rank": self._lh_rank,
                            "iter": self._lh_iter,
                            "scheduled_tokens": getattr(scheduler_output, "total_num_scheduled_tokens", -1),
                            "wall_ns": r.end_ns - r.start_ns,
                            "sync_ns": r.sync_ns,
                            "stream_sync_ns": r.stream_sync_ns,
                            "event_sync_ns": r.event_sync_ns,
                            "other_sync_ns": r.other_sync_ns,
                            "sync_calls": r.sync_calls,
                            "stream_sync_calls": r.stream_sync_calls,
                            "event_sync_calls": r.event_sync_calls,
                        }) + "\n")
