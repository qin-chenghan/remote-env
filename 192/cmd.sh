#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。续跑：用清华源装剩余 180 依赖 + pip check + verify + activation。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
R=/home/qch/env/resume_corex311.sh
L=/home/qch/env/resume_corex311.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：续跑 pip(清华源)+verify"

  echo
  echo "===== 1. 现状确认 ====="
  docker exec "$CT" bash -lc '
    unset PYTHONHOME PYTHONPATH
    echo "venv py: $(/opt/corex311/bin/python -V 2>&1)"
    echo "已装 dist-info: $(ls -d /opt/corex311/lib/python3.11/site-packages/*.dist-info 2>/dev/null | wc -l)"
    echo "manifest 存在? $(ls -d /opt/corex311-manifest 2>/dev/null || echo 无)"
    ps -eo pid,args | grep -E "pip|install_in_container" | grep -v grep | head -3
  '

  echo
  echo "===== 2. 写续跑脚本 $R ====="
  cat > "$R" <<'EOS'
#!/usr/bin/env bash
set -euo pipefail
bundle=/mnt/corex311-bundle
prefix=/opt/python-3.11.6
venv=/opt/corex311
manifest=/opt/corex311-manifest

unset PYTHONHOME PYTHONPATH PIP_TARGET PIP_PREFIX PIP_USER PIP_CONSTRAINT PIP_NO_INDEX
export PYTHONNOUSERSITE=1 PIP_DISABLE_PIP_VERSION_CHECK=1
source /home/qch/env/set_proxy.sh
export PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
export PIP_TRUSTED_HOST=pypi.tuna.tsinghua.edu.cn

echo "[resume start] $(date '+%F %T')"
echo "-- pip install (tuna) --"
"$venv/bin/python" -m pip install --retries 10 --timeout 120 --only-binary=:all: \
    --find-links "$bundle/vendor" --requirement "$bundle/requirements.txt"
echo "-- pip check --"
"$venv/bin/python" -m pip --isolated check
echo "-- manifest + verify --"
install -d -m 755 "$manifest"
install -m 644 "$bundle/requirements.txt" "$bundle/verify_corex311.py" "$manifest/"
"$venv/bin/python" "$manifest/verify_corex311.py" --bundle "$manifest" \
    --expected-prefix "$venv" --output "$venv/corex311-cpu-verification.json"
"$venv/bin/python" "$bundle/configure_activation.py"
echo "[resume done] rc=$? $(date '+%F %T')"
EOS
chmod +x "$R"; head -5 "$R"

  echo
  echo "===== 3. 后台启动续跑（容器内）====="
  : > "$L"
  docker exec -d "$CT" bash -lc "bash /home/qch/env/resume_corex311.sh > $L 2>&1"
  sleep 5
  echo "-- 容器内进程 --"
  docker exec "$CT" bash -lc "ps -eo pid,etime,args | grep -E 'resume_corex311|pip' | grep -v grep | head -5"
  echo "-- 日志头 --"
  docker exec "$CT" bash -lc "tail -10 $L 2>/dev/null"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
