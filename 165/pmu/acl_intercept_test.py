#!/usr/bin/env python3
"""验证 LD_PRELOAD 的 liblitehost.so 能否拦到昇腾的 aclrtSynchronize*。

不起 vLLM。直接 ctypes 调 aclrtSynchronizeStream，外面套 litehost_begin/end，
看 litehost 是否把这次调用记进 stream_sync_ns / stream_sync_calls。

判定：
  stream_sync_calls >= 1  拦截生效
  = 0                     拦截失败（符号没走 preload 的包装）

用法（容器内，需 LD_PRELOAD）：
  LD_PRELOAD=/path/liblitehost.so python3 acl_intercept_test.py
"""
import ctypes
import ctypes.util
import os
import sys


class Result(ctypes.Structure):
    # 与 litehost.c 的 result_t 字段顺序一致
    _fields_ = [
        ("start_ns", ctypes.c_uint64), ("end_ns", ctypes.c_uint64),
        ("thread_cpu_ns", ctypes.c_uint64), ("sync_ns", ctypes.c_uint64),
        ("stream_sync_ns", ctypes.c_uint64), ("event_sync_ns", ctypes.c_uint64),
        ("other_sync_ns", ctypes.c_uint64), ("sync_calls", ctypes.c_uint64),
        ("stream_sync_calls", ctypes.c_uint64), ("event_sync_calls", ctypes.c_uint64),
        ("other_sync_calls", ctypes.c_uint64), ("graph_launch_calls", ctypes.c_uint64),
    ]


def main():
    print("LD_PRELOAD =", os.environ.get("LD_PRELOAD", "(未设置)"))
    lib = ctypes.PyDLL(None)
    try:
        lib.litehost_abi_version.restype = ctypes.c_int
        lib.litehost_build_version.restype = ctypes.c_char_p
        abi = lib.litehost_abi_version()
        ver = lib.litehost_build_version().decode()
        print(f"litehost abi={abi} version={ver}")
    except AttributeError as e:
        print("!! 主程序里找不到 litehost 符号，LD_PRELOAD 没挂上:", e)
        return 2

    # 按名字加载，让 LD_PRELOAD 的查找链生效（绝对路径会绕过 preload，测不出真问题）
    mode = os.environ.get("ACL_LOAD_MODE", "name")
    if mode == "path":
        cands = [
            "/usr/local/Ascend/cann-9.1.0/aarch64-linux/lib64/libascendcl.so",
            "/usr/local/Ascend/cann-9.1.0/aarch64-linux/devlib/libascendcl.so",
        ]
        path = next((p for p in cands if os.path.exists(p)), None)
        if not path:
            print("!! 找不到 libascendcl.so")
            return 2
        print("ascendcl (按路径) =", path)
        acl = ctypes.CDLL(path)
    else:
        print("ascendcl 按名字加载: libascendcl.so")
        acl = ctypes.CDLL("libascendcl.so")

    print("aclrtSynchronizeStream 解析到:", hex(ctypes.cast(acl.aclrtSynchronizeStream, ctypes.c_void_p).value))
    print("litehost 里 aclrtSynchronizeStream:", end=" ")
    try:
        print(hex(ctypes.cast(lib.aclrtSynchronizeStream, ctypes.c_void_p).value))
    except AttributeError:
        print("(litehost 未导出)")

    acl.aclInit.argtypes = [ctypes.c_char_p]
    acl.aclrtSetDevice.argtypes = [ctypes.c_int32]
    acl.aclrtSynchronizeStream.argtypes = [ctypes.c_void_p]
    acl.aclrtSynchronizeStream.restype = ctypes.c_int

    rc = acl.aclInit(None)
    print("aclInit =", rc)
    rc = acl.aclrtSetDevice(0)
    print("aclrtSetDevice(0) =", rc)
    if rc != 0:
        print("!! 设卡失败，无法继续")
        return 2

    # 直接用 null 流：aclrtSynchronizeStream(NULL) 同步默认流，参数合法
    lib.litehost_begin.argtypes = []
    lib.litehost_begin.restype = ctypes.c_int
    lib.litehost_end.argtypes = [ctypes.POINTER(Result)]
    lib.litehost_end.restype = ctypes.c_int

    r = Result()
    if lib.litehost_begin() != 0:
        print("!! litehost_begin 失败")
        return 2
    for _ in range(3):
        acl.aclrtSynchronizeStream(None)
    if lib.litehost_end(ctypes.byref(r)) != 0:
        print("!! litehost_end 失败")
        return 2

    print("\n--- litehost 记录 ---")
    print(f"  sync_calls         = {r.sync_calls}")
    print(f"  stream_sync_calls  = {r.stream_sync_calls}")
    print(f"  stream_sync_ns     = {r.stream_sync_ns}")
    print(f"  event_sync_calls   = {r.event_sync_calls}")
    print(f"  other_sync_calls   = {r.other_sync_calls}")
    print(f"  graph_launch_calls = {r.graph_launch_calls}")

    acl.aclrtResetDevice(0) if hasattr(acl, "aclrtResetDevice") else None
    acl.aclFinalize() if hasattr(acl, "aclFinalize") else None

    if r.stream_sync_calls >= 1:
        print("\nRESULT: INTERCEPT_OK —— LD_PRELOAD 拦到了昇腾同步调用")
        return 0
    print("\nRESULT: INTERCEPT_FAILED —— 调用了 3 次 aclrtSynchronizeStream，litehost 一次没记到")
    return 1


if __name__ == "__main__":
    sys.exit(main())
