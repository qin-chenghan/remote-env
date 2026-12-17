# hugetext 代码段透明大页跨机器构建与使能指南

本文说明如何在另一台 Linux 机器或容器中，从 `hugetext` 源码构建 CPython 原生扩展，并在 Python 服务启动时启用代码段透明大页（THP）。配套脚本为 [`build_hugetext.sh`](./build_hugetext.sh)。

## 1. 工作原理概览

`hugetext` 由 Python 控制层和 `_hugetext` 原生扩展组成。启动时，`sitecustomize.py` 读取 `HUGETEXT_LIBS` 并调用 `hugetext.install()`。原生扩展在当前进程中查找匹配目标库的只读可执行映射，将 2 MiB 对齐的内部区域复制到匿名映射，调用 `madvise(MADV_HUGEPAGE)`，恢复为只读可执行权限，然后用 `mremap(MREMAP_FIXED)` 放回原虚拟地址。

这样做保留了原映射的地址和代码字节。内核可能将匿名映射合并为 2 MiB THP。`madvise` 只是提示，`install()` 返回成功也不代表所有页已经成为大页，需要查看 `AnonHugePages` 验证实际结果。

## 2. 目标机器的前置条件

在目标机器和目标容器中准备以下条件：

1. Linux 内核，并能访问 `/proc/self/maps` 和 `/proc/self/smaps`。
2. THP 已启用。检查 `cat /sys/kernel/mm/transparent_hugepage/enabled`。常见可用值包括 `always` 或 `madvise`，若为 `never`，需由宿主机管理员按机器策略调整。
3. 确认 PMD 大页大小。检查 `cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size`，通常是 `2097152` 字节，也就是 2 MiB。
4. C 编译工具链和 Python 开发头文件，且与目标 Python 版本、ABI、CPU 架构匹配。需要 `gcc` 或兼容编译器、Python headers，以及项目 `setup.py` 所需的其他构建依赖。
5. `hugetext` 源码目录。源码至少需要包含 `pkg/setup.py`、`pkg/src/_hugetext.c` 和 `pkg/src/hugetext.py`。
6. 运行服务时使用与构建时一致的 Python 环境。不要把为 CPython 3.11 或 AArch64 构建的 `.so` 直接用于其他 Python 版本或架构。

容器内 THP 能否启用通常由宿主机内核和容器权限决定。若容器中读到 `never`，或运行时大页统计一直为零，应先检查宿主机策略、容器挂载和内核日志。

## 3. 获取并放置文件

将 `hugetext` 源码仓库放到目标机器。将 [`build_hugetext.sh`](./build_hugetext.sh) 复制到目标机器可访问的位置，例如：

```bash
mkdir -p /opt/hugetext-tools
cp build_hugetext.sh /opt/hugetext-tools/
chmod 755 /opt/hugetext-tools/build_hugetext.sh
```

脚本默认值对应本次服务器环境：

```text
源码目录   /home/z30059427/hugetext_20261112
Python     /opt/corex311-cpython-vllm/bin/python3
部署目录   <源码目录>/runtime
```

其他机器应通过环境变量覆盖默认路径，避免依赖这些特定目录。

## 4. 从源码构建

### 4.1 进入与服务一致的环境

如果服务运行在 Docker 容器里，应在同一容器镜像和同一个 Python 环境中构建。示例：

```bash
docker exec -it <容器名> /bin/bash
```

先确认 Python、编译器和 THP 状态：

```bash
/path/to/python3 -V
/path/to/python3 -c 'import sys, platform, sysconfig; print(sys.executable); print(platform.machine()); print(sysconfig.get_config_var("SOABI"))'
gcc --version
cat /sys/kernel/mm/transparent_hugepage/enabled
cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size
```

### 4.2 执行构建脚本

把下面的路径替换成目标机器上的实际路径：

```bash
HUGETEXT_SOURCE_DIR=/path/to/hugetext \
HUGETEXT_PYTHON=/path/to/python3 \
HUGETEXT_DEPLOY_DIR=/opt/hugetext/runtime \
bash /opt/hugetext-tools/build_hugetext.sh
```

脚本依次执行以下操作：

1. 检查源码目录、`setup.py`、Python 程序和 Python 控制模块是否存在。
2. 打印 Python 版本、机器架构和 `SOABI`，便于记录构建环境。
3. 在 `pkg` 目录执行 `python setup.py build_ext --inplace`，由当前 Python 的构建配置编译 `_hugetext`。
4. 确认 `pkg/src` 只生成一个 `_hugetext*.so`。
5. 将 `.so` 和 `hugetext.py` 复制到部署目录，并生成 `sitecustomize.py` 启动钩子。
6. 使用目标 Python 验证三个模块都能从部署目录导入。

成功后，部署目录应至少包含：

```text
runtime/
├── _hugetext.cpython-...so
├── hugetext.py
└── sitecustomize.py
```

保留构建日志以及 Python 版本、架构、`SOABI` 信息。目标服务升级 Python、基础镜像或 CPU 架构后，应在新环境重新构建。

## 5. 启用方式

在启动 Python 服务的同一条命令环境中设置 `PYTHONPATH` 和 `HUGETEXT_LIBS`。示例中的目标库名称是本次 vLLM 环境使用的值，其他服务需按实际加载的共享库路径调整：

```bash
PYTHONPATH=/opt/hugetext/runtime${PYTHONPATH:+:$PYTHONPATH} \
HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' \
bash /path/to/start_service.sh
```

直接启动 Python 程序时：

```bash
PYTHONPATH=/opt/hugetext/runtime${PYTHONPATH:+:$PYTHONPATH} \
HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' \
/path/to/python3 /path/to/server.py
```

`sitecustomize.py` 会在 Python 启动初始化时自动导入。它只在 `HUGETEXT_LIBS` 非空时导入 `hugetext` 并调用 `install()`。`HUGETEXT_LIBS` 是逗号分隔的路径子串列表，`libtorch_cpu` 会匹配实际映射路径中包含该字符串的库。

若 Python 程序采用 `-S` 参数，标准启动初始化会跳过 `site`，`sitecustomize.py` 因而不会自动加载。使用 `-S` 时需要在应用代码中显式导入并初始化，或调整启动方式。

## 6. 对长驻服务逐进程核验

### 6.1 单进程快速验证

```bash
PYTHONPATH=/opt/hugetext/runtime${PYTHONPATH:+:$PYTHONPATH} \
HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' \
/path/to/python3 - <<'PY'
import torch
import numpy
import hugetext

print("torch", torch.__version__)
print("numpy", numpy.__version__)
print(hugetext.report())
PY
```

检查每个目标库的 `status` 和 `anon_huge_kb`。仅看到 `_hugetext` 已导入，只能证明扩展可加载，不能证明目标映射已替换或已经获得 THP。

### 6.2 保存启动报告

若当前版本支持 `HUGETEXT_REPORT`，可让每个进程写出自己的 JSON 报告：

```bash
mkdir -p /tmp/hugetext-report
PYTHONPATH=/opt/hugetext/runtime${PYTHONPATH:+:$PYTHONPATH} \
HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' \
HUGETEXT_REPORT=/tmp/hugetext-report \
bash /path/to/start_service.sh
```

```bash
for report in /tmp/hugetext-report/*.json; do
    echo "=== ${report} ==="
    cat "${report}"
done
```

要核验服务的每个 worker，应确认报告文件对应所有相关 PID。服务主进程的成功结果不能代表 worker 已成功启用。

### 6.3 直接读取进程的匿名可执行大页

```bash
pid=<目标进程PID>
awk '
/^[[:xdigit:]]+-[[:xdigit:]]+[[:space:]]/ {
    exec_anon = ($2 == "r-xp" && NF == 5)
}
exec_anon && /^AnonHugePages:/ { total += $2 }
END { printf "匿名执行段大页=%.0f MiB\\n", total / 1024 }
' "/proc/${pid}/smaps"
```

此汇总是进程内匿名可执行映射的大页总量，可能包含其他来源的映射。要将结果归属到特定共享库，需结合 `/proc/<pid>/maps` 和相应的 `smaps` 段逐段检查。

## 7. 常见问题

| 现象 | 检查方向 |
| --- | --- |
| `setup.py` 编译失败 | 确认编译器、Python headers、项目构建依赖已安装，且选择了服务实际使用的 Python |
| `ImportError` 或 `.so` 找不到 | 检查部署目录是否同时包含 `_hugetext*.so`、`hugetext.py` 和 `sitecustomize.py`，并确认 `PYTHONPATH` 指向该目录 |
| `wrong ELF class` 或加载器报架构错误 | 重新在目标 CPU 架构和目标容器中构建，不要复用其他架构产物 |
| Python ABI 不匹配 | 用目标 Python 重建，检查扩展文件名中的 CPython ABI 标签及 `SOABI` |
| `status` 不是 `ok` | 检查目标库是否已加载、路径子串是否匹配、映射是否为私有只读可执行映射，以及地址区间是否有足够的 2 MiB 对齐部分 |
| `status: ok` 但 `AnonHugePages` 为零或较小 | 检查 THP 策略、内核内存压力、容器对 THP 状态的可见性，并在服务运行一段时间后复查 |
| 主进程有报告但 worker 没有 | 确认 worker 继承了环境变量，且确实由同一 Python 环境启动；逐 PID 核验 |

## 8. 安全与适用范围

- 该扩展会替换进程地址空间中的映射，必须先在目标镜像和代表性负载下做功能与稳定性验证，再用于生产服务。
- 匹配条件来自 `HUGETEXT_LIBS` 的路径子串。应从目标进程 `/proc/<pid>/maps` 确认实际库名，避免使用过宽的子串。
- 大页收益取决于库代码段的可对齐大小、THP 策略和内核运行状况。启用本身不保证端到端延迟下降。
- 它处理的是进程虚拟内存中的文件代码映射，不是 GPU 显存，也不等同于预留静态 HugeTLB 页。

## 9. 本次环境的原始构建命令

本次 `corex5-py311` 容器使用的原命令如下。它适用于该容器中的固定路径和 CPython 3.11 环境：

```bash
cd /home/z30059427/hugetext_20261112/pkg
/opt/corex311-cpython-vllm/bin/python3 setup.py build_ext --inplace
```

跨机器构建建议调用随文提供的 [`build_hugetext.sh`](./build_hugetext.sh)，并显式设置源码目录、Python 路径和部署目录。
