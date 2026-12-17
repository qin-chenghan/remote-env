# mimalloc
## 设计原理

mimalloc 是微软开源的高性能通用内存分配器，主要通过分层内存管理、空闲链表分片（Free List Sharding）和内存复用机制，降低动态内存分配与释放开销。mimalloc v3 在此基础上进一步优化了线程间内存共享和页面复用机制，兼顾多线程并发性能与内存利用率。本次使用版本为 v3.6.1。

### 内存组织与分配流程

mimalloc 采用 Heap、Theap、Page、Block 和 Arena 等层次组织内存。Heap 管理逻辑堆，Theap 维护所属 Heap 的线程本地分配状态，按照对象大小类别（Size Class）管理 Page。每个 Page 管理同一大小类别的 Block，Arena 则为 Page 提供底层内存空间。

内存分配时，根据申请大小选择对应的 Page，并从空闲链表中快速获取 Block；内存释放时，通过 Page Map 定位所属 Page，分别处理本线程释放和跨线程释放操作。

### 核心设计

- **空闲链表分片（Free List Sharding）**：每个 Page 独立维护 `free`、`local_free` 和 `xthread_free` 三个空闲链表，分离内存分配、本地释放和跨线程释放操作，缩短常见操作路径，降低多线程同步开销。
- **线程间页面复用（Page Stealing）**：支持线程接管符合条件的 Page，提高线程间内存共享与复用效率，减少因线程独占页面产生的内存浪费。
- **内存局部性优化**：将相同大小类别的对象集中在 Page 中管理，使分配时间相近的对象更可能位于相近的内存区域，改善空间局部性和缓存利用率。
- **内存回收优化**：通过延迟 Purge 机制提高空闲内存的复用效率，减少频繁回收和重新提交内存带来的开销。
- **NUMA 局部性优化**：支持 NUMA-local Arena 分配策略，通过 Arena 与 NUMA 节点的关联，改善内存访问局部性，降低远端内存访问概率。

### 选型原因

mimalloc 在小对象分配、多线程并发释放、内存局部性和内存回收方面具有设计优势，这些特点与 vLLM CPU 侧运行时的内存管理需求具有较高的匹配度，因此选用 mimalloc 进行 CPU 侧内存分配器优化。
## 构建
源码包：https://github.com/microsoft/mimalloc/releases，
版本：mimalloc-v3.6.1-linux-arm64.tar.gz
编译器：gcc version 12.3.1 (openEuler 12.3.1-111.oe2403sp3) (GCC)
构建：

```bash
cmake .. \
  -DCMAKE_BUILD_TYPE=Release \
  -DMI_BUILD_SHARED=ON \
  -DMI_BUILD_STATIC=ON \
  -DMI_BUILD_OBJECT=OFF \
  -DMI_BUILD_TESTS=OFF \
  -DMI_OPT_ARCH=OFF \
  -DMI_PROFILE=OFF \
  -DMI_STATS=OFF \
  -DCMAKE_INSTALL_PREFIX=${INSTALL_TO_PATH}

make -j8
```
## 使能
当前天数测试场景使能LD_PRELOAD，及参数设置：

```bash
LD_PRELOAD="$HOST_TOOLKIT/liblitehost.so:${INSTALL_TO_PATH}/mimalloc-3.6.1/build6/libmimalloc.so.3.6"
MIMALLOC_PURGE_DELAY=5000
MIMALLOC_ARENA_IS_NUMA_LOCAL=1

```
