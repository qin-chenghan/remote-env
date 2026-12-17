#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。部署四份脚本+dry-run；若 /home 余量不足，把多余模型后台 scp 到 184，校验后删源。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
REMOTE=root@141.61.11.184
RDIR=/home/models/141.61.11.192.bak
MVLOG=/tmp/mv_models_rest_192to184.log
MVSCRIPT=/tmp/mv_models_rest.sh

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署脚本+dry-run；必要时后台搬多余模型到 184"

  echo
  echo "===== 1. 部署四份脚本 ====="
  for f in vllmBench_lite_final_torch_base.sh vllmBench_lite_final_torch_opt.sh \
           vllmBench_lite_final_ixsys_base.sh vllmBench_lite_final_ixsys_opt.sh; do
    if [ -f "$DIR/$f" ]; then
      if cmp -s "$DIR/$f" "$D/$f"; then echo "UNCHANGED: $f"; continue; fi
      cp -f "$DIR/$f" "$D/$f"; chmod +x "$D/$f"
      bash -n "$D/$f" && echo "deployed+syntax OK: $f" || echo "SYNTAX FAIL: $f"
    else
      echo "MISS in repo: $f"
    fi
  done
  ls -l "$D"/vllmBench_lite_final_*.sh

  echo
  echo "===== 2. 依赖路径检查 ====="
  for p in \
    /opt/corex311-cpython-vllm/bin/python3 \
    /opt/corex311/bin/python3 \
    /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/kernel.py \
    /home/qch/plugins/hugetext/runtime/hugetext.py \
    /home/qch/plugins/hugetext/runtime/sitecustomize.py \
    /home/qch/plugins/hugetext/runtime/_hugetext.cpython-311-x86_64-linux-gnu.so \
    /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 \
    /home/qch/plugins/ext_build \
    /home/qch/scripts/litehost_perf/procutil.py \
    /home/qch/scripts/litehost_perf/lhctl.py \
    /usr/local/corex/bin/ixsys; do
    [ -e "$p" ] && echo "OK   $p" || echo "MISS $p"
  done

  echo
  echo "===== 3. 四份脚本 dry-run ====="
  for spec in torch_base torch_opt ixsys_base ixsys_opt; do
    echo "---- $spec ----"
    docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_${spec}.sh" 2>&1 | tail -6
  done

  echo
  echo "===== 4. 磁盘与模型现状 ====="
  df -h /home | tail -1
  echo "--- /home/models ---"
  ls -la /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null | sort -h
  echo "--- 多余模型是否被任务引用（应为空）---"
  grep -rl "MiMo-7B-Base\|Qwen3.5-27B-GPTQ-Int4" /home/qch/scripts /home/qch/plugins 2>/dev/null | head -5 || true

  echo
  echo "===== 5. 若余量不足 70G：后台搬多余模型到 184 ====="
  FREE_G=$(df --output=avail -BG /home 2>/dev/null | tail -1 | tr -dc '0-9')
  echo "FREE_G=${FREE_G:-unknown}"
  if [ -n "$FREE_G" ] && [ "$FREE_G" -lt 70 ]; then
    # 待搬清单：两个多余模型（Qwen3-32B/8B 已搬过）
    MODELS=()
    for m in MiMo-7B-Base Qwen3.5-27B-GPTQ-Int4; do
      [ -d "/home/models/$m" ] && MODELS+=("$m")
    done
    echo "待搬: ${MODELS[*]:-无}"
    if [ ${#MODELS[@]} -gt 0 ]; then
      if [ -f "$MVSCRIPT" ] && pgrep -f "$MVSCRIPT" >/dev/null 2>&1; then
        echo "已有搬迁进程运行中: $(pgrep -af "$MVSCRIPT" | head -2)"
      else
        # 先验证 184 免密
        if ssh -o BatchMode=yes -o ConnectTimeout=8 "$REMOTE" 'mkdir -p '"$RDIR"' && echo ok' 2>/dev/null | grep -q ok; then
          cat > "$MVSCRIPT" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
REMOTE=root@141.61.11.184
RDIR=/home/models/141.61.11.192.bak
LOG=/tmp/mv_models_rest_192to184.log
echo "[start] $(date '+%F %T')" >> "$LOG"
for m in MiMo-7B-Base Qwen3.5-27B-GPTQ-Int4; do
  SRC="/home/models/$m"
  [ -d "$SRC" ] || continue
  echo "[$m] scp start $(date '+%F %T')" >> "$LOG"
  scp -r -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8 "$SRC" "$REMOTE:$RDIR/" >> "$LOG" 2>&1
  rc=$?
  if [ $rc -ne 0 ]; then echo "[$m] scp FAIL rc=$rc" >> "$LOG"; continue; fi
  # 校验：文件数 + 总字节
  src_n=$(find "$SRC" -type f | wc -l)
  src_b=$(find "$SRC" -type f -printf '%s\n' | awk '{s+=$1} END {print s+0}')
  dst=$(ssh -o BatchMode=yes "$REMOTE" "test -d $RDIR/$m && echo yes")
  dst_n=$(ssh -o BatchMode=yes "$REMOTE" "find $RDIR/$m -type f | wc -l")
  dst_b=$(ssh -o BatchMode=yes "$REMOTE" "find $RDIR/$m -type f -printf '%s\n' | awk '{s+=\$1} END {print s+0}'")
  echo "[$m] verify src n=$src_n b=$src_b | dst n=$dst_n b=$dst_b" >> "$LOG"
  if [ "$dst" = yes ] && [ "$src_n" = "$dst_n" ] && [ "$src_b" = "$dst_b" ]; then
    rm -rf "$SRC"
    echo "[$m] verified, source removed $(date '+%F %T')" >> "$LOG"
  else
    echo "[$m] VERIFY MISMATCH, source kept" >> "$LOG"
  fi
done
echo "[all done] $(date '+%F %T')" >> "$LOG"
SCRIPT
          chmod +x "$MVSCRIPT"
          : > "$MVLOG"
          setsid nohup bash "$MVSCRIPT" >/dev/null 2>&1 < /dev/null &
          sleep 5
          echo "-- 后台搬迁已启动 --"
          pgrep -af "$MVSCRIPT|scp .*models" | head -4
          tail -5 "$MVLOG" 2>/dev/null
        else
          echo "!! 到 184 免密失败，未启动搬迁"
        fi
      fi
    fi
  else
    echo "余量 >= 70G，暂不搬"
  fi

  echo
  echo "===== 6. 运行环境 ====="
  echo "--- GPU ---"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,memory.total --format=csv,noheader 2>&1 | head -4
  echo "--- 8848 ---"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
  echo "--- 现有结果目录 ---"
  du -sh /home/qch/scripts/litehost_perf/vllmBench/* 2>/dev/null | tail -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
echo "进度: tail -f $MVLOG ; df -h /home ; ssh 184 du -sh $RDIR/*"
