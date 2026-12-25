#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读（阻塞等待）**。监控 235 TP2 base/opt 并行链直到结束，输出最终结果。
# 完成标记：链日志出现 `parallel chain done`（rc 值随之打印）；最多等 2400s。
# 避免自匹配：判活读 /proc/<pid>/cmdline 并排除自身/父进程，不用 pgrep -f 裸匹配。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
B=$P/vllmBench-tp2/tp2-base_20261225_162654
O=$P/vllmBench-tp2/tp2-opt_20261225_162654

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 阻塞监控：等 235 TP2 并行链结束（最多 2400s）"
  echo

  docker exec "$CT" bash -lc "
    self=\$\$
    log=\$(ls -t $P/chain_235_tp2_par_*.log 2>/dev/null | head -1)
    echo \"log=\$log\"
    chain_alive() {
      for f in /proc/[0-9]*/cmdline; do
        pid=\${f#/proc/}; pid=\${pid%/cmdline}
        [ \"\$pid\" = \"\$self\" ] && continue
        [ \"\$pid\" = \"\$PPID\" ] && continue
        cl=\$(tr '\\0' ' ' < \"\$f\" 2>/dev/null || true)
        case \"\$cl\" in *chain_235_tp2_parallel.sh*) return 0;; esac
      done
      return 1
    }
    done_marker() { grep -q 'parallel chain done' \"\$log\" 2>/dev/null; }
    for i in \$(seq 1 80); do
      if done_marker; then echo \"READY i=\$i\"; break; fi
      if ! chain_alive; then
        sleep 3
        if done_marker; then echo \"READY(after exit) i=\$i\"; break; fi
        echo \"CHAIN_GONE_WITHOUT_DONE i=\$i\"; break
      fi
      if [ \$((i % 2)) -eq 1 ]; then
        echo \"[\$(date '+%T')] i=\$i base_json=\$(ls $B/*.json 2>/dev/null | grep -v process | wc -l) opt_json=\$(ls $O/*.json 2>/dev/null | grep -v process | wc -l) base_sum=\$(ls $B/summary.csv 2>/dev/null | wc -l) opt_sum=\$(ls $O/summary.csv 2>/dev/null | wc -l)\"
      fi
      sleep 30
    done
    echo '===== chain log 尾部 ====='
    grep -E 'START|END|rc=|parallel chain done|服务就绪|全部完成' \"\$log\" 2>/dev/null | tail -20
    echo '-- tail 15 --'; tail -15 \"\$log\" 2>/dev/null
  " 2>&1

  echo
  echo "===== 两个结果目录 ====="
  docker exec "$CT" bash -lc "
    for d in $B $O; do
      echo \"== \$(basename \$d) ==\"
      echo \"  cases=\$(ls \$d/bs8_*.json 2>/dev/null | wc -l)/9  summary=\$(ls \$d/summary.csv 2>/dev/null | wc -l)  host_summary=\$(ls \$d/host_summary/report.txt 2>/dev/null | wc -l)\"
      [ -f \"\$d/summary.csv\" ] && tail -3 \"\$d/summary.csv\"
      [ -f \"\$d/host_summary/report.txt\" ] && grep -E '^FINAL' \"\$d/host_summary/report.txt\" | tail -12
    done
  " 2>&1

  echo
  echo "===== opt 生效证据 ====="
  docker exec "$CT" bash -lc "
    s=$O/logs/server.log
    for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
      printf '%-40s %s\n' \"\$pat\" \"\$(grep -c \"\$pat\" \$s 2>/dev/null)\"
    done
    echo \"hugetext reports: \$(ls $O/hugetext 2>/dev/null | wc -l)\"
    echo '-- opt errors --'; grep -E 'ERROR|Traceback' \$s 2>/dev/null | tail -5
    echo '-- base errors --'; grep -E 'ERROR|Traceback' $B/logs/server.log 2>/dev/null | tail -5
  " 2>&1

  echo
  echo "===== 进程 / 端口 / 显存（链结束时服务应已清理） ====="
  docker exec "$CT" bash -lc "
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
  " 2>&1
  /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E 'MiB /' | head -6 || true

  echo
  echo "### 完成：监控退出"
} 2>&1 | tee "$OUT"
