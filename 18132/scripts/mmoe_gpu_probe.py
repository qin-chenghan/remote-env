"""18132 din_mmoe GPU 单档探测（在 NGC rootfs 里跑）：B 行前向，OOM/失败退出码 3。
用法: python3 mmoe_gpu_probe.py <B> <ITERS>
输出一行 JSON: {"batch": B, "ok": true, "mean_ms", "rows_per_s", "peak_mb", "iters"}
"""
import json, os, sys, time
import numpy as np
import tensorflow as tf

MODEL_DIR = "/home/qch/models/din_mmoe/saved_model/1"
FIELD_LENS = (157, 16, 16, 3)
B = int(sys.argv[1])
ITERS = int(sys.argv[2]) if len(sys.argv) > 2 else 1

def make_row(seed):
    return ";".join(
        ",".join(str((i * (37 + k) + seed + k * 100) % 1000 + 1) for i in range(n))
        for k, n in enumerate(FIELD_LENS))

tf.compat.v1.disable_eager_execution()
g = tf.Graph()
try:
    with g.as_default():
        cfg = tf.compat.v1.ConfigProto()
        cfg.gpu_options.allow_growth = True
        sess = tf.compat.v1.Session(config=cfg)
        meta = tf.compat.v1.saved_model.loader.load(sess, [tf.saved_model.SERVING], MODEL_DIR)
        sig = meta.signature_def["serving_default"]
        in_name = sig.inputs["model_input"].name
        out_name = sig.outputs["model_output"].name
        rows = np.array([make_row(1 + i) for i in range(B)], dtype=object)
        # 一次前向（判能否放下）
        t0 = time.perf_counter()
        out = sess.run(out_name, feed_dict={in_name: rows})
        first_ms = (time.perf_counter() - t0) * 1e3
        lat = []
        for _ in range(ITERS):
            t0 = time.perf_counter()
            sess.run(out_name, feed_dict={in_name: rows})
            lat.append((time.perf_counter() - t0) * 1e3)
    mean_ms = float(np.mean(lat)) if lat else first_ms
    print(json.dumps({"batch": B, "ok": True, "first_ms": round(first_ms, 2),
                      "mean_ms": round(mean_ms, 2),
                      "rows_per_s": round(B * 1000.0 / mean_ms, 1),
                      "out": list(out.shape), "iters": ITERS}))
except Exception as e:
    print(json.dumps({"batch": B, "ok": False, "err": str(e)[:300]}))
    sys.exit(3)
