#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
SRC=/home/qch/pgo/Python-3.11.6
OBJ=/home/qch/pgo/v1/obj
PREFIX=/home/qch/opt/cpython-vllm/V1
PROF=/home/qch/pgo/prof/gcda
USE='-fprofile-use -fprofile-correction'
DIAG='-fopt-info-inline-optimized-missed'
JOBS=${JOBS:-64}
rm -rf "$OBJ"; mkdir -p "$OBJ" "$PREFIX"
cd "$OBJ"
echo "[$(date '+%F %T')] configure..."
bash "$SRC/configure" \
  --prefix="$PREFIX" --enable-shared --enable-optimizations \
  --with-lto --with-ensurepip=install \
  CC=/usr/bin/gcc CXX=/usr/bin/g++ \
  AR=/usr/bin/gcc-ar RANLIB=/usr/bin/gcc-ranlib \
  LDFLAGS="-Wl,-rpath,$PREFIX/lib" > /home/qch/pgo/v1_configure.log 2>&1
echo "[$(date '+%F %T')] patch Makefile (profile-use)..."
USE="$USE" DIAG="$DIAG" python3 - "$OBJ/Makefile" <<'PY'
import os,re,sys
p=sys.argv[1]; t=open(p).read()
use=os.environ['USE']; diag=os.environ['DIAG']
for var in ('CFLAGS_NODIST','LDFLAGS_NODIST'):
    assert not re.search(r'^%s[ \t]*[:+?]?=' % var, t, re.M), var
t='CFLAGS_NODIST = %s %s\nLDFLAGS_NODIST = %s %s -v\n' % (use, diag, use, diag) + t
# 禁止默认 PGO 训练（虽无 -fprofile-generate，但 madefile all->profile-opt 会调用训练）
t,n=re.subn(r'^all:[ \t]+profile-opt[ \t]*$','all: build_all',t,flags=re.M)
print("patched ok, all-fix n=",n)
open(p,'w').write(t)
PY
echo "[$(date '+%F %T')] place gcda into $OBJ ..."
# 业务 profile 的 gcda 位于  $PROF/pgo/g1/obj/<rel>
SRCP=$PROF/home/qch/pgo/g1/obj
n=0
cd "$SRCP"
find . -name '*.gcda' -print0 | while IFS= read -r -d '' f; do
  rel="${f#./}"
  mkdir -p "$OBJ/$(dirname "$rel")"
  cp -f "$SRCP/$rel" "$OBJ/$rel"
done
echo "placed: $(find $OBJ -name '*.gcda' | wc -l)"
cd "$OBJ"
echo "[$(date '+%F %T')] make build_all -j$JOBS ..."
make -j"$JOBS" build_all > /home/qch/pgo/v1_make.log 2>&1
echo "[$(date '+%F %T')] make altinstall..."
make altinstall > /home/qch/pgo/v1_install.log 2>&1
echo "[$(date '+%F %T')] verify..."
"$PREFIX/bin/python3.11" -V
"$PREFIX/bin/python3.11" -c 'import sysconfig; print("CFLAGS_NODIST:", sysconfig.get_config_var("PY_CFLAGS_NODIST"))'
echo "-- 是否残留 PGO 桥接(应无) --"
nm -D "$PREFIX/lib/libpython3.11.so.1.0" 2>/dev/null | grep -E '_PyPGO_' || echo "no _PyPGO_ (good)"
echo "[$(date '+%F %T')] V1 DONE"