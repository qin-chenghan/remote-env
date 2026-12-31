#!/usr/bin/env bash
# 18132: 建 /home/qch/venv-tf-gpu（TF 2.19.1 + CUDA cu12 全量 aarch64 wheel，离线安装）
#   输入：/home/qch/transfer/xhs-18132-tf-gpu-wheels-arm64.tar.gz（2.0G）
#   输出：/home/qch/venv-tf-gpu；装完冒烟 tf.config.list_physical_devices('GPU')
#   纯 /home/qch 下操作，不进系统目录，不装系统包。
set -uo pipefail

TARBALL=/home/qch/transfer/xhs-18132-tf-gpu-wheels-arm64.tar.gz
WHEELS_DIR=/home/qch/wheels-tf-gpu
VENV=/home/qch/venv-tf-gpu
LOG="$WHEELS_DIR/install.log"

echo "### install_tf_gpu start $(date -u +%FT%TZ)"
if [[ ! -s "$TARBALL" ]]; then
  echo "!! tarball 不存在: $TARBALL"; exit 11
fi
mkdir -p "$WHEELS_DIR"
if [[ ! -d "$WHEELS_DIR/wheelhouse-tf-gpu" ]]; then
  tar -xzf "$TARBALL" -C "$WHEELS_DIR" || { echo "!! 解包失败"; exit 12; }
fi
echo "whl count: $(ls "$WHEELS_DIR/wheelhouse-tf-gpu" 2>/dev/null | wc -l)"

rm -rf "$VENV"
python3 -m venv "$VENV"
PY="$VENV/bin/python"; PIP="$VENV/bin/pip"
"$PIP" install --no-index --find-links "$WHEELS_DIR/wheelhouse-tf-gpu" \
  tensorflow==2.19.1 2>&1 | tail -12
echo "pip_rc=$?"

echo "-- 版本 --"
"$PY" -c 'import tensorflow as tf; print("tf", tf.__version__, "built_cuda", tf.test.is_built_with_cuda())' 2>&1 | tail -2
echo "-- GPU 设备 --"
"$PY" -c 'import tensorflow as tf; print("gpus:", tf.config.list_physical_devices("GPU")); print("devices:", tf.config.list_physical_devices())' 2>&1 | tail -4
echo "-- 装完冒烟：din_mmoe GPU 前向 --"
MODEL_DIR=/home/qch/models/din_mmoe/saved_model/1
if [[ -d "$MODEL_DIR" ]]; then
  timeout 900 "$PY" - <<'PY' 2>&1 | tail -12
import numpy as np, tensorflow as tf
tf.compat.v1.disable_eager_execution()
FIELD_LENS=(157,16,16,3)
def make_row(seed):
    return ";".join(",".join(str((i*(37+k)+seed+k*100)%1000+1) for i in range(n)) for k,n in enumerate(FIELD_LENS))
g=tf.Graph()
with g.as_default():
    cfg=tf.compat.v1.ConfigProto(); cfg.gpu_options.allow_growth=True
    sess=tf.compat.v1.Session(config=cfg)
    meta=tf.compat.v1.saved_model.loader.load(sess,[tf.saved_model.SERVING],"/home/qch/models/din_mmoe/saved_model/1")
    sig=meta.signature_def["serving_default"]
    in_name=sig.inputs["model_input"].name; out_name=sig.outputs["model_output"].name
    rows=np.array([make_row(1+i) for i in range(3)],dtype=object)
    out=sess.run(out_name, feed_dict={in_name: rows})
    print("mmoe GPU output", out.shape); print(out)
PY
  echo "mmoe_gpu_smoke_rc=$?"
fi

date -u +%FT%TZ > "$WHEELS_DIR/done"
echo "### install_tf_gpu done $(date -u +%FT%TZ)"
