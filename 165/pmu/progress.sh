#!/usr/bin/env bash
# 只读：查看正在运行的 cmd.sh 的下载进度，不干扰它。
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
L=$(ls -t "$DIR"/tmp/2*.log 2>/dev/null | head -1)
echo "== 最新日志: $L ($(date -r "$L" '+%H:%M:%S') 最后写入，现在 $(date '+%H:%M:%S')) =="
grep -vE '^\+ ' "$L" | tail -14 | cut -c1-160
echo
echo "== 是否仍在运行 =="
ps -eo pid,etime,stat,args | grep -E "[c]md\.sh|[i]mage_pull\.py" | cut -c1-150
echo
echo "== 落盘情况 =="
du -sh /home/qch/images 2>/dev/null
ls -la /home/qch/images/ 2>/dev/null | head -8
echo "-- 已下载的层数 --"
ls /home/qch/images/*.blobs/ 2>/dev/null | grep -vc "\.part$"
echo "-- 正在下载的层（.part）--"
ls -la /home/qch/images/*.blobs/*.part 2>/dev/null | awk '{printf "%.1f MB  %s\n", $5/1e6, $9}' | sed 's#.*/##'
echo
echo "== 网络是否有数据进来（2 秒内收包字节数）=="
a=$(cat /sys/class/net/*/statistics/rx_bytes | awk '{s+=$1} END{print s}')
sleep 2
b=$(cat /sys/class/net/*/statistics/rx_bytes | awk '{s+=$1} END{print s}')
awk -v a="$a" -v b="$b" 'BEGIN{printf "%.2f MB/s（整机）\n", (b-a)/2/1e6}'
