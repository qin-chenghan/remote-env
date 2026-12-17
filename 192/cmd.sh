#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 PGO 第 1 步：腾空间(删已load的23G tar) + 容器内挂 tmpfs /pgo + 后台构建 G1(插桩+LTO CPython 3.11.6)。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
B=/home/qch/pgo_g1_build.sh
L=/home/qch/pgo_g1_build.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：192 PGO 第1步 —— 腾空间 + G1 构建"

  echo
  echo "===== 1. 腾空间：删已 load 的镜像 tar（23G，镜像已在 docker 里）====="
  ls -lh /home/qch/env/corex5-py311-x86.tar 2>/dev/null && rm -f /home/qch/env/corex5-py311-x86.tar && echo "deleted tar"
  df -h /home / | grep -vE '^tmpfs|^devtmpfs'

  echo
  echo "===== 2. 容器内环境确认 ====="
  docker exec "$CT" bash -lc '
    echo "gcc: $(gcc -dumpfullversion)  target: $(gcc -dumpmachine)"
    ls /usr/lib/gcc/x86_64-linux-gnu/13/include/gcov.h 2>&1
    echo "tmpfs/root df:"; df -h / /tmp | tail -2
    echo "/opt/corex311 size: $(du -sh /opt/corex311 2>/dev/null | cut -f1)"
    echo "python3.11(源码编译): $(ls -l /opt/python-3.11.6/bin/python3.11 2>/dev/null)"
  ' 2>&1 | head -20

  echo
  echo "===== 3. 容器内挂 tmpfs /pgo（构建用，不占 /home）====="
  docker exec "$CT" bash -lc 'mkdir -p /pgo && (mountpoint -q /pgo || mount -t tmpfs -o size=100G tmpfs /pgo) && df -h /pgo | tail -1'

  echo
  echo "===== 4. 解 CPython 源到 /pgo ====="
  docker exec "$CT" bash -lc 'cd /pgo && [ -d Python-3.11.6 ] || tar xf /home/qch/env/corex5-py311-x86_64-20261105/Python-3.11.6.tar.xz; ls /pgo'

  echo
  echo "===== 5. 写 G1 构建脚本 -> $B ====="
  cat > "$B" <<'EOS'
#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
SRC=/pgo/Python-3.11.6
OBJ=/pgo/g1/obj
PREFIX=/opt/cpython-vllm/G1
GEN='-fprofile-generate -fprofile-update=atomic'
JOBS=${JOBS:-64}
mkdir -p "$OBJ" "$PREFIX"
cd "$OBJ"
echo "[$(date '+%F %T')] configure..."
bash "$SRC/configure" \
  --prefix="$PREFIX" --enable-shared --enable-optimizations \
  --with-lto --with-ensurepip=install \
  CC=/usr/bin/gcc CXX=/usr/bin/g++ \
  AR=/usr/bin/gcc-ar RANLIB=/usr/bin/gcc-ranlib \
  LDFLAGS="-Wl,-rpath,$PREFIX/lib" > /pgo/g1_configure.log 2>&1
echo "[$(date '+%F %T')] patch Makefile..."
GEN="$GEN" python3 - "$OBJ/Makefile" <<'PY'
import os,re,sys
p=sys.argv[1]; t=open(p).read()
gen=os.environ['GEN']
t,n=re.subn(r'^all:[ \t]+profile-opt[ \t]*$','all: build_all',t,flags=re.M)
assert n==1, ('all: profile-opt not found', n)
for var in ('CFLAGS_NODIST','LDFLAGS_NODIST'):
    assert not re.search(r'^%s[ \t]*[:+?]?=' % var, t, re.M), var
t='CFLAGS_NODIST = %s\nLDFLAGS_NODIST = %s -v\n' % (gen, gen) + t
t,n=re.subn(r'^(LIBRARY_OBJS[ \t]*=)[ \t]*\\$', lambda m: m.group(1)+' gcov_bridge.o \\', t, count=1, flags=re.M)
assert n==1, ('LIBRARY_OBJS', n)
open(p,'w').write(t)
print("patched ok")
PY
cat > "$OBJ/gcov_bridge.c" <<'C'
/* Training-only control object linked INTO G1 libpython; not a Python module. */
#define _GNU_SOURCE
#include <gcov.h>
#include <dlfcn.h>
#include <stddef.h>
#define EXPORT __attribute__((visibility("default")))
EXPORT const char *_PyPGO_BridgeVersion(void) { return "cpy311-gcc-pgo-bridge-v1"; }
EXPORT void _PyPGO_Reset(void) { __gcov_reset(); }
EXPORT void _PyPGO_Dump(void) { __gcov_dump(); }
EXPORT const char *_PyPGO_ResetOwner(void) {
    Dl_info d; return dladdr((void *)&__gcov_reset, &d) ? d.dli_fname : NULL;
}
EXPORT const char *_PyPGO_DumpOwner(void) {
    Dl_info d; return dladdr((void *)&__gcov_dump, &d) ? d.dli_fname : NULL;
}
C
echo "[$(date '+%F %T')] compile gcov_bridge.o..."
gcc -O2 -std=c11 -fPIC -fno-lto -fno-profile-generate -fno-profile-arcs -fno-test-coverage \
    -Wall -Wextra -Werror -c "$OBJ/gcov_bridge.c" -o "$OBJ/gcov_bridge.o"
echo "[$(date '+%F %T')] make build_all -j$JOBS..."
make -j"$JOBS" build_all > /pgo/g1_make.log 2>&1
echo "[$(date '+%F %T')] make altinstall..."
make altinstall > /pgo/g1_install.log 2>&1
echo "[$(date '+%F %T')] verify..."
"$PREFIX/bin/python3.11" -V
"$PREFIX/bin/python3.11" -c 'import sysconfig; print("CFLAGS_NODIST:", sysconfig.get_config_var("PY_CFLAGS_NODIST"))'
nm -D "$PREFIX/lib/libpython3.11.so.1.0" | grep -E '_PyPGO_|__gcov_dump' | head
echo "[$(date '+%F %T')] G1 DONE"
EOS
  chmod +x "$B"

  echo
  echo "===== 6. 后台启动 G1 构建 ====="
  : > "$L"
  docker exec -d "$CT" bash -lc "bash $B > $L 2>&1"
  sleep 10
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'configure|make|gcc' | head -5"
  echo "-- 日志头 --"; tail -15 "$L" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
