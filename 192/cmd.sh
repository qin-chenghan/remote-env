#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。V1 反馈编译（-fprofile-use + LTO）：新 obj、放置业务 gcda、后台构建。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
B=/home/qch/scripts/pgo-build/pgo_v1_build.sh
L=/home/qch/scripts/pgo-build/pgo_v1_build.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：V1 反馈编译"

  echo
  echo "===== 1. 采集产物检查 ====="
  docker exec "$CT" bash -lc '
    echo "gcda: $(find /pgo/prof/gcda -name "*.gcda" | wc -l)  size: $(du -sh /pgo/prof/gcda | cut -f1)"
    echo "相对路径样例:"; find /pgo/prof/gcda -name "*.gcda" | head -3
    echo "gcda 里有没有 ceval:"; find /pgo/prof/gcda -name "ceval.gcda"
  ' 2>&1 | head -10

  echo
  echo "===== 2. 写 V1 构建脚本 -> $B ====="
  cat > "$B" <<'EOS'
#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
SRC=/pgo/Python-3.11.6
OBJ=/pgo/v1/obj
PREFIX=/opt/cpython-vllm/V1
PROF=/pgo/prof/gcda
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
  LDFLAGS="-Wl,-rpath,$PREFIX/lib" > /pgo/v1_configure.log 2>&1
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
SRCP=$PROF/pgo/g1/obj
n=0
cd "$SRCP"
find . -name '*.gcda' -print0 | while IFS= read -r -d '' f; do
  rel="${f#./}"
  mkdir -p "$OBJ/$(dirname "$rel")"
  cp -f "$SRCP/$rel" "$OBJ/$rel"
done
echo "placed: $(find $OBJ -name '*.gcda' | wc -l)"
echo "[$(date '+%F %T')] make build_all -j$JOBS ..."
make -j"$JOBS" build_all > /pgo/v1_make.log 2>&1
echo "[$(date '+%F %T')] make altinstall..."
make altinstall > /pgo/v1_install.log 2>&1
echo "[$(date '+%F %T')] verify..."
"$PREFIX/bin/python3.11" -V
"$PREFIX/bin/python3.11" -c 'import sysconfig; print("CFLAGS_NODIST:", sysconfig.get_config_var("PY_CFLAGS_NODIST"))'
echo "-- 是否残留 PGO 桥接(应无) --"
nm -D "$PREFIX/lib/libpython3.11.so.1.0" 2>/dev/null | grep -E '_PyPGO_' || echo "no _PyPGO_ (good)"
echo "[$(date '+%F %T')] V1 DONE"
EOS
  chmod +x "$B"

  echo
  echo "===== 3. 后台启动 V1 构建 ====="
  : > "$L"
  docker exec -d "$CT" bash -lc "bash $B > $L 2>&1"
  sleep 12
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'configure|make|gcc' | head -4"
  echo "-- 日志头 --"; tail -12 "$L" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
