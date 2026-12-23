#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
SRC=/home/qch/pgo/Python-3.11.6
OBJ=/home/qch/pgo/g1/obj
PREFIX=/home/qch/opt/cpython-vllm/G1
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
  LDFLAGS="-Wl,-rpath,$PREFIX/lib" > /home/qch/pgo/g1_configure.log 2>&1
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
make -j"$JOBS" build_all > /home/qch/pgo/g1_make.log 2>&1
echo "[$(date '+%F %T')] make altinstall..."
make altinstall > /home/qch/pgo/g1_install.log 2>&1
echo "[$(date '+%F %T')] verify..."
"$PREFIX/bin/python3.11" -V
"$PREFIX/bin/python3.11" -c 'import sysconfig; print("CFLAGS_NODIST:", sysconfig.get_config_var("PY_CFLAGS_NODIST"))'
nm -D "$PREFIX/lib/libpython3.11.so.1.0" | grep -E '_PyPGO_|__gcov_dump' | head
echo "[$(date '+%F %T')] G1 DONE"