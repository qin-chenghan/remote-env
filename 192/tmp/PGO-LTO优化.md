# CPython 特定工作负载 PGO + LTO

## 设计原理

PGO（Profile-Guided Optimization，反馈引导优化）是一种基于程序实际运行数据指导编译器优化的技术。传统 CPython PGO 通常使用默认测试集作为训练负载，通过插桩收集程序执行次数、分支及控制流等信息，再利用 Profile 反馈进行二次编译。

本次采用 Workload-Specific PGO（特定工作负载 PGO）策略，以实际 vLLM 推理任务替代 CPython 默认测试集作为训练负载，使编译器获得更符合目标业务执行特征的 Profile。同时结合 LTO（Link Time Optimization，链接时优化），在链接阶段进行跨编译单元优化，进一步提升代码优化空间。

### PGO 训练与反馈流程

采用两阶段编译方式：首先构建启用 PGO 插桩和 LTO 的 CPython，使用该版本运行实际 vLLM 推理负载，采集 API、Engine 和 Worker 多进程的 GCC Profile；随后合并各进程的 Profile 数据，将其用于 CPython 二次编译，生成面向目标业务工作负载的 PGO + LTO 优化版本。

具体步骤：

1. **插桩编译**：使用 `-fprofile-generate` 构建 CPython 插桩版本，在运行时记录代码执行信息。
2. **业务 Profile 采集**：使用插桩版 CPython 启动 vLLM 推理服务，执行实际业务负载，采集 API、Engine 和 Worker 进程产生的 GCC Profile 数据。
3. **Profile 合并**：使用 GCC 工具链提供的 `gcov-tool` 合并多进程 Profile，形成业务训练数据。
4. **反馈编译**：使用 `-fprofile-use` 读取业务 Profile，重新编译 CPython，生成针对目标业务优化的解释器。

两个阶段均启用 LTO，结合运行时反馈与跨编译单元优化。

### 核心设计

- **特定工作负载训练**：使用真实 vLLM 推理任务代替 CPython 默认测试集，使 Profile 更贴近目标业务的执行路径。
- **多进程 Profile 采集**：覆盖 API、Engine 和 Worker 进程，采集不同进程角色的运行反馈。
- **采集窗口控制**：通过 Profile Reset/Dump 控制正式采集窗口，尽量排除模型初始化和预热阶段的干扰。
- **Profile 合并与复用**：使用 GCC 工具链合并各进程产生的 Profile，并映射到后续编译对象目录。
- **PGO + LTO 组合优化**：在反馈编译阶段同时启用 PGO 和 LTO，结合运行时反馈与跨编译单元优化。

### 选型原因

CPython 默认测试集与 vLLM 实际推理场景的执行路径存在差异，默认 PGO 生成的 Profile 不一定能够充分反映目标业务的执行特征。

通过真实 vLLM 工作负载采集 Profile，可以使 CPython 的编译优化更加贴近业务实际运行情况，同时保留 LTO 带来的跨编译单元优化能力。

## 构建

源码：CPython 3.11.6

架构：ARM64（aarch64）

编译器：GCC 13.3.0

优化等级：`-O3`

构建方式：插桩编译、业务 Profile 采集、反馈优化编译。

### 1. 插桩版 CPython

基础配置：

```bash
./configure \
  --prefix=${INSTALL_PREFIX} \
  --enable-shared \
  --enable-optimizations \
  --with-lto \
  --with-ensurepip=install \
  CC=/usr/bin/gcc \
  CXX=/usr/bin/g++ \
  AR=/usr/bin/gcc-ar \
  RANLIB=/usr/bin/gcc-ranlib \
  LDFLAGS="-Wl,-rpath,${INSTALL_PREFIX}/lib"
```

在生成的 Makefile 中注入 PGO 插桩参数：

```makefile
CFLAGS_NODIST = -fprofile-generate -fprofile-update=atomic
LDFLAGS_NODIST = -fprofile-generate -fprofile-update=atomic -v
```

同时将默认 `all` 构建目标从 `profile-opt` 调整为 `build_all`，避免自动执行 CPython 默认测试集的 PGO 训练。

关键编译参数：

```text
-O3
-fprofile-generate
-fprofile-update=atomic
-flto
-fuse-linker-plugin
-ffat-lto-objects
-flto-partition=none
```

另外，为了实现运行期间的 Profile Reset/Dump，在 CPython 构建过程中增加独立的桥接对象 `gcov_bridge.o`，并将其加入 `libpython` 的 `LIBRARY_OBJS`。

桥接对象单独编译，不参与 PGO 和 LTO：

```bash
gcc -O2 -std=c11 \
  -fPIC -fno-lto \
  -fno-profile-generate \
  -fno-profile-arcs \
  -fno-test-coverage \
  -Wall -Wextra -Werror \
  -c gcov_bridge.c -o gcov_bridge.o
```

随后执行：

```bash
make -j$(nproc) build_all
make -j$(nproc) altinstall
```

最终生成带有 PGO 插桩能力和 Reset/Dump 控制接口的共享版 CPython。

### 2. 业务反馈优化版 CPython

基础配置与插桩版保持一致，使用独立的构建目录和安装目录：

```bash
./configure \
  --prefix=${INSTALL_PREFIX} \
  --enable-shared \
  --enable-optimizations \
  --with-lto \
  --with-ensurepip=install \
  CC=/usr/bin/gcc \
  CXX=/usr/bin/g++ \
  AR=/usr/bin/gcc-ar \
  RANLIB=/usr/bin/gcc-ranlib \
  LDFLAGS="-Wl,-rpath,${INSTALL_PREFIX}/lib"
```

关键编译参数：

```text
-O3
-fprofile-use
-fprofile-correction
-fopt-info-inline-optimized-missed
-fno-semantic-interposition
-flto
-fuse-linker-plugin
-ffat-lto-objects
-flto-partition=none
```

其中：

- `-fprofile-use`：读取业务运行采集的 Profile，指导编译器优化。
- `-fprofile-correction`：对反馈数据中的计数不一致进行修正。
- `-fopt-info-inline-optimized-missed`：输出函数内联优化成功及未成功的信息，便于分析编译器优化决策。
- `-fno-semantic-interposition`：允许编译器在满足语义条件时进行更积极的优化。
- `-flto`：启用链接时优化。
- `-fuse-linker-plugin`：启用链接器插件，支持 LTO。
- `-ffat-lto-objects`：生成同时包含 LTO 中间表示和普通目标代码的对象文件。
- `-flto-partition=none`：采用不进行分区的 LTO 链接策略。

反馈编译阶段通过 `CFLAGS_NODIST` 和 `LDFLAGS_NODIST` 注入 PGO 使用参数，并将合并后的 `.gcda` 文件放入对应的 CPython 构建对象目录。

最终版本不再包含插桩阶段的 `-fprofile-generate` 和 Reset/Dump 桥接对象。

实际构建通过 `sysconfig` 中的 `PY_CFLAGS_NODIST` 和 `PY_LDFLAGS_NODIST` 检查 PGO、LTO 参数是否生效。

## Profile 采集

业务场景：vLLM V1 推理引擎。

模型：Qwen3-32B-W8A8。

并行配置：TP=4，4 个 Worker。

采集环境：

```bash
UMD_MAXCOMMANDBUFFERSIZE=65536
PYTHONHASHSEED=0
```

其中 UMD 参数设置在服务端环境，保证训练环境与后续性能测试环境一致。

Profile 采集通过 GCC 的 `GCOV_PREFIX` 和 `GCOV_PREFIX_STRIP` 控制数据输出位置，为不同进程分配独立的 Profile 目录。

通过编入 `libpython` 的 Reset/Dump 桥接接口，控制各进程 Profile 计数器的清零和数据保存，完成业务执行数据采集。

采集完成后，使用 `gcov-tool merge` 合并各进程产生的 `.gcda` 文件，并将合并结果映射到反馈优化版对应的构建对象目录，供二次编译使用。

## 使能

PGO 和 LTO 均在 CPython 编译阶段完成，不需要通过 `LD_PRELOAD` 等运行时方式额外开启。

业务运行时使用反馈优化版对应的 Python 解释器，或基于该解释器创建 venv，原有 PyTorch、vLLM 等业务依赖保持不变。

通过解释器身份、实际加载的 `libpython` 路径及编译配置检查，确认业务进程使用的是优化后的 CPython。

## 性能验证

对比版本：

- 默认 PGO + LTO：使用 CPython 默认测试负载生成 Profile。
- 业务 PGO + LTO：使用实际 vLLM 推理负载生成 Profile。

采用 LiteHost H 作为 HOST 侧主要评价指标，H = T - S。

独立配对确认实验结果：

| 指标 | 结果 |
|---|---:|
| 独立配对 | 4 组 |
| Fresh Server | 8/8 |
| H 几何平均改善 | **2.262%** |
| 平均节省 H | 88.31 ms |
| 正向配对 | 4/4 |
| 近似 95% 区间 | [1.562%, 2.957%] |

四组独立配对均取得 HOST H 正向改善，表现出较好的重复一致性，验证了基于实际业务工作负载进行 CPython 定制化 PGO + LTO 优化的可行性。

本次优化重点在于改善 CPython HOST 执行效率，端到端吞吐量不作为主要验收指标。