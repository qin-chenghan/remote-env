#!/usr/bin/env python3
"""为昇腾（Ascend CANN）构建 liblitehost.so。

与 build_corex.py 的关系：计数内核（litehost.c 的 lh_sync_enter/leave）完全复用，
只是把被拦截的符号从天数的 ix* 换成昇腾的 aclrt*。两边产出的 S/H/G 口径一致。

拦截三个同步点（与天数一一对应）：
  aclrtSynchronizeStream(stream)   -> 流同步（kind=1）
  aclrtSynchronizeEvent(event)     -> 事件同步（kind=2）
  aclrtSynchronizeDevice(void)     -> 设备同步（kind=3）

用法（在 165 容器内）：
  python3 build_ascend.py --cann-root /usr/local/Ascend/cann-9.1.0 --out liblitehost.so
"""
from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
VERSION = "0.4.0-compat"

# name -> (arity, kind)；kind 与 litehost.c 的 lh_sync_enter 约定一致
APIS = {
    "aclrtSynchronizeStream": (1, 1),
    "aclrtSynchronizeEvent": (1, 2),
    "aclrtSynchronizeDevice": (0, 3),
    # torch_npu 内部走的是带超时的变体，真正阻塞等设备的多半在这里
    "aclrtSynchronizeStreamWithTimeout": (2, 1),
    "aclrtSynchronizeEventWithTimeout": (2, 2),
    "aclrtSynchronizeDeviceWithTimeout": (1, 3),
}

TRAITS = '''
#include <atomic>
#include <tuple>
#include <type_traits>
#include "litehost_internal.h"
template<class> struct traits;
template<class R,class...A>struct traits<R(*)(A...)>{using ret=R;using args=std::tuple<A...>;static constexpr int n=sizeof...(A);template<int I>using arg=typename std::tuple_element<I,args>::type;};
template<class R,class...A>struct traits<R(*)(A...)noexcept>:traits<R(*)(A...)>{};
'''


def source(header: str, mapping: dict) -> str:
    out = "#include " + json.dumps(str(header)) + "\n" + TRAITS
    for name, (arity, kind) in mapping.items():
        ident = "wrap_" + name
        tr = "t_" + name
        fn = "f_" + name
        args = ",".join(f"{tr}::arg<{i}> a{i}" for i in range(arity)) or "void"
        vals = ",".join(f"a{i}" for i in range(arity))
        out += f'''using {fn}=decltype(&::{name});using {tr}=traits<{fn}>;
static_assert({tr}::n=={arity},"Unexpected API arity for {name}");
extern "C" {tr}::ret {ident}({args}) __asm__("{name}");
extern "C" {tr}::ret {ident}({args}){{static std::atomic<{fn}>p{{nullptr}};auto f=p.load(std::memory_order_acquire);if(!f){{f=reinterpret_cast<{fn}>(lh_next("{name}"));p.store(f,std::memory_order_release);}}lh_sync_enter({kind});auto r=f({vals});lh_sync_leave();return r;}}
static_assert(std::is_convertible<{fn},decltype(&{ident})>::value,"Wrapper type mismatch for {name}");
'''
    return out


def digest(p: Path) -> str:
    import hashlib
    return hashlib.sha256(p.read_bytes()).hexdigest()


def atomic_json(p: Path, obj) -> None:
    tmp = p.with_suffix(p.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2) + "\n")
    tmp.replace(p)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cann-root", type=Path, default=Path("/usr/local/Ascend/cann-9.1.0"))
    ap.add_argument("--header", type=Path, help="默认在 CANN 里找 acl/acl_rt.h")
    ap.add_argument("--out", type=Path, default=ROOT / "liblitehost.so")
    ap.add_argument("--cc", default=os.environ.get("CC", "cc"))
    ap.add_argument("--cxx", default=os.environ.get("CXX", "c++"))
    a = ap.parse_args()
    a.out = a.out.resolve()
    a.out.parent.mkdir(parents=True, exist_ok=True)
    logpath = a.out.with_suffix(".build.log")
    log = logpath.open("w")

    def run(cmd):
        log.write("$ " + shlex.join(map(str, cmd)) + "\n")
        log.flush()
        p = subprocess.run(list(map(str, cmd)), capture_output=True, text=True, timeout=180)
        log.write(p.stdout + p.stderr + f"\nrc={p.returncode}\n")
        log.flush()
        return p

    def undefined_syms(obj):
        out = run(["nm", "-u", obj]).stdout
        return {l.split()[-1].split("@")[0] for l in out.splitlines() if l.split()}

    try:
        cann = a.cann_root.resolve()
        # 定位 SDK 头文件与库
        header = a.header
        if header is None:
            cands = list(cann.glob("*/include/acl/acl_rt.h")) + list(cann.glob("include/acl/acl_rt.h"))
            if not cands:
                raise RuntimeError(f"acl_rt.h not found under {cann}")
            header = cands[0]
        header = header.resolve()
        lib = next((x for x in [cann / "aarch64-linux/lib64/libascendcl.so",
                                cann / "aarch64-linux/devlib/libascendcl.so"] if x.is_file()), None)
        if lib is None:
            raise RuntimeError(f"libascendcl.so not found under {cann}")
        inc_root = header.parent.parent  # .../include，供 #include "acl/acl_rt.h"

        # 用 nm 确认库确实导出这些符号
        exp = run(["nm", "-D", "--defined-only", lib]).stdout
        exports = {l.split()[-1].split("@")[0] for l in exp.splitlines() if l.split()}
        missing = set(APIS) - exports
        if missing:
            raise RuntimeError(f"Missing required aclrt exports: {sorted(missing)}")

        cc = shlex.split(a.cc)
        cxx = shlex.split(a.cxx)
        flags = ["-I", str(inc_root), "-I", str(ROOT)]

        with tempfile.TemporaryDirectory(prefix=".lhasc-", dir=a.out.parent) as tmpd:
            tmp = Path(tmpd)
            # 逐个符号验证：头文件能声明、且编出来是未定义引用（运行期由 LD_PRELOAD 接管）
            mapping = {}
            for name, (arity, kind) in APIS.items():
                probe = tmp / "probe.cpp"
                obj = tmp / "probe.o"
                probe.write_text(
                    "#include " + json.dumps(str(header)) + "\n"
                    f'extern "C" {{ __attribute__((used)) decltype(&::{name}) lh_probe = &::{name}; }}\n')
                p = run(cxx + ["-std=c++17", "-fPIC", "-O0", *flags, "-c", probe, "-o", obj])
                if p.returncode:
                    raise RuntimeError(f"declaration failed for {name}")
                if name not in undefined_syms(obj):
                    raise RuntimeError(f"{name} not an external reference (statically bound?)")
                mapping[name] = (arity, kind)

            gen = tmp / "ascend.cpp"
            gen.write_text(source(header, mapping))

            commands = [
                cc + ["-O2", "-std=c11", "-fPIC", "-Wall", "-Wextra", "-c", str(ROOT / "litehost.c"), "-o", str(tmp / "c.o")],
                cxx + ["-O2", "-std=c++17", "-fPIC", "-Wall", "-Wextra", *flags, "-c", str(gen), "-o", str(tmp / "a.o")],
                cxx + ["-shared", "-Wl,-z,defs", str(tmp / "c.o"), str(tmp / "a.o"), "-ldl", "-o", str(tmp / "liblitehost.so")],
            ]
            for cmd in commands:
                if run(cmd).returncode:
                    raise RuntimeError("Compilation failed; inspect " + str(logpath))

            built = tmp / "liblitehost.so"
            syms = run(["nm", "-D", "--defined-only", str(built)]).stdout
            actual = {l.split()[-1].split("@")[0] for l in syms.splitlines() if l.split()}
            if set(mapping) - actual:
                raise RuntimeError("Output export check failed")

            a.out.with_suffix(".wrappers.cpp").write_text(gen.read_text())
            a.out.with_suffix(".exports.txt").write_text(syms)
            os.chmod(built, 0o755)
            os.replace(built, a.out)
            atomic_json(a.out.with_suffix(".build.json"), {
                "version": VERSION, "target": "ascend",
                "library_sha256": digest(a.out),
                "header": str(header), "header_sha256": digest(header),
                "runtime": str(lib.resolve()),
                "mapping": {k: list(v) for k, v in mapping.items()},
            })
        print("BUILD PASS: " + str(a.out))
        print("version=" + VERSION)
        print("Typed entries: " + ", ".join(mapping))
        return 0
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as e:
        print(f"BUILD FAILED: {e}\nLog: {logpath}", file=sys.stderr)
        return 2
    finally:
        log.close()


if __name__ == "__main__":
    raise SystemExit(main())
