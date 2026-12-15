#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮写入：投放启动器，后台拉起 base 采集，立即返回（不等采集）。"

  S=/home/qch/scripts/litehost_perf
  T="$S/launch_1215_base.sh"
  base64 -d > "$T" <<'B64EOF'
IyEvdXNyL2Jpbi9lbnYgYmFzaAojIDIwMyBiYXNlIOmHh+mbhuWQr+WKqOWZqO+8iOeLrOeri+S6
jiBjbWQuc2jvvIzlkI7lj7Dov5DooYzvvIkKc2V0IC11byBwaXBlZmFpbApEPSJkb2NrZXIgLUgg
dW5peDovLy92YXIvcnVuL2RvY2tlci1vbGQuc29jayIKQ1Q9Y29yZXg1LXB5MzExClM9L2hvbWUv
cWNoL3NjcmlwdHMvbGl0ZWhvc3RfcGVyZgpMT0c9IiRTLzEyMTUtZmluYWwtYmFzZS1sYXVuY2gu
bG9nIgpQSURGPSIkUy8xMjE1LWZpbmFsLWJhc2UucGlkIgoKZWNobyAiPT09IOmihOajgCAkKGRh
dGUgJyslRiAlVCcpID09PSIKZWNobyAtbiAicG9ydCA4ODQ4OiAiCiREIGV4ZWMgIiRDVCIgYmFz
aCAtbGMgJ3NzIC1sdG4gMj4vZGV2L251bGwgfCBncmVwIC1xICI6ODg0OCAiICYmIGVjaG8gQlVT
WSB8fCBlY2hvIEZSRUUnIDI+JjEgfCB0YWlsIC0xCmVjaG8gIkdQVSBmcmVlIE1pQjoiCiREIGV4
ZWMgIiRDVCIgYmFzaCAtbGMgJ2l4c21pIC0tcXVlcnktZ3B1PW1lbW9yeS5mcmVlIC0tZm9ybWF0
PWNzdixub2hlYWRlcixub3VuaXRzIDI+JjEgfCBoZWFkIC00JwplY2hvIC1uICIvaG9tZSBhdmFp
bDogIgpkZiAtaCAvaG9tZSB8IGF3ayAnTlI9PTJ7cHJpbnQgJDR9JwoKaWYgcGdyZXAgLWYgJ3Zs
bG1CZW5jaF9saXRlX2ZpbmFsX2Jhc2Uuc2gnID4vZGV2L251bGwgMj4mMTsgdGhlbgogIGVjaG8g
IkVSUk9SOiDlt7LmnIkgYmFzZSDph4fpm4blnKjot5HvvIzpgIDlh7oiCiAgZXhpdCAyCmZpCgpl
Y2hvICI9PT0g5ZCv5YqoICQoZGF0ZSAnKyVGICVUJykgPT09Igpub2h1cCAkRCBleGVjICIkQ1Qi
IGJhc2ggLWxjICJiYXNoICRTL3ZsbG1CZW5jaF9saXRlX2ZpbmFsX2Jhc2Uuc2giID4gIiRMT0ci
IDI+JjEgJgpMUD0kIQplY2hvICIkTFAiID4gIiRQSURGIgplY2hvICJsYXVuY2hlcl9waWQ9JExQ
ICBsb2c9JExPRyIKc2xlZXAgNDUKZWNobyAiPT09IDQ1cyDlkI7nirbmgIEgPT09Igp0YWlsIC01
ICIkTE9HIiAyPi9kZXYvbnVsbAplY2hvIC1uICLov5vnqIs6ICIKcGdyZXAgLWYgJ3ZsbG1CZW5j
aF9saXRlX2ZpbmFsX2Jhc2Uuc2gnID4vZGV2L251bGwgMj4mMSAmJiBlY2hvIFJVTk5JTkcgfHwg
ZWNobyAiTk9UIFJVTk5JTkciCg==
B64EOF
  chmod +x "$T"
  echo "-- 投放 --"
  ls -l "$T"
  bash -n "$T" && echo "语法OK"

  echo
  echo "-- 快速预检 --"
  D="docker -H unix:///var/run/docker-old.sock"
  $D exec corex5-py311 bash -lc 'ss -ltn 2>/dev/null | grep -q ":8848 " && echo "8848=占用" || echo "8848=空闲"' 2>&1 | tail -1
  df -h /home | awk 'NR==2{print "/home 可用 "$4}'

  echo
  echo "-- 已有 base 在跑？ --"
  if pgrep -f 'vllmBench_lite_final_base.sh' >/dev/null 2>&1; then
    echo "RUNNING（不重复启动）"
  else
    echo "none -> 后台启动"
    setsid nohup bash "$T" > /dev/null 2>&1 < /dev/null &
    echo "launcher 已分离，pid=$!"
  fi

  echo
  echo "-- 3 秒后确认 --"
  sleep 3
  tail -6 "$S/1215-final-base-launch.log" 2>/dev/null || echo "(日志尚未生成)"
  echo -n "base 进程: "
  pgrep -f 'vllmBench_lite_final_base.sh' >/dev/null 2>&1 && echo RUNNING || echo "启动中/未起"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
