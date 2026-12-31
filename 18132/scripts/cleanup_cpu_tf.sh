#!/usr/bin/env bash
# 18132: 清理纯 CPU 的 TensorFlow 安装（/home/qch 下）：
#   - /home/qch/venv-tf（TF 2.15.1 CPU-only）
#   - /home/qch/venv-tf-gpu（TF 2.19.1，PyPI aarch64 wheel 是 CPU-only，nvidia-cu12 白装）
#   - /home/qch/wheels-tf-gpu、wheelhouse-tf（若在 /home/qch/wheels）
#   保留 /home/qch/models/din_mmoe（模型数据）。
#   只删 /home/qch 下的 venv/wheel；不碰系统。
set -uo pipefail

echo "### cleanup_cpu_tf $(date -u +%FT%TZ)"
du -sh /home/qch/venv-tf /home/qch/venv-tf-gpu /home/qch/wheels-tf-gpu /home/qch/wheels/wheelhouse-tf 2>/dev/null

rm -rf /home/qch/venv-tf /home/qch/venv-tf-gpu /home/qch/wheels-tf-gpu 2>/dev/null
rm -rf /home/qch/wheels/wheelhouse-tf 2>/dev/null
rm -f /home/qch/transfer/xhs-18132-tf-gpu-wheels-arm64.tar.gz 2>/dev/null

echo "-- 剩余 --"
ls -d /home/qch/venv-* /home/qch/wheels* 2>/dev/null
ls /home/qch/wheels 2>/dev/null
du -sh /home/qch/models/din_mmoe 2>/dev/null
echo "-- /home/qch 占用 --"
du -sh /home/qch 2>/dev/null
df -h /home | tail -1
echo "### cleanup done"
