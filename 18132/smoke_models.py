#!/usr/bin/env python3
"""18132 三模型冒烟（用 via 对应 venv 跑）：python smoke_models.py <qwen|bert|mmoe>"""
import sys

MODELS = "/home/qch/models"
which = sys.argv[1] if len(sys.argv) > 1 else "all"

def qwen():
    import torch
    from vllm import LLM, SamplingParams
    print("[qwen] torch", torch.__version__, "cuda", torch.cuda.is_available())
    llm = LLM(model=f"{MODELS}/Qwen3-0.6B", max_model_len=2048,
              gpu_memory_utilization=0.5, enforce_eager=True)
    out = llm.generate(["The capital of France is"], SamplingParams(max_tokens=16, temperature=0))
    print("OUT:", repr(out[0].outputs[0].text))

def bert():
    import torch
    from transformers import AutoTokenizer, BertForMaskedLM
    m = f"{MODELS}/bert-base-uncased"
    tok = AutoTokenizer.from_pretrained(m)
    model = BertForMaskedLM.from_pretrained(m).eval()
    dev = "cuda" if torch.cuda.is_available() else "cpu"
    model.to(dev)
    inp = tok("the capital of france is [MASK].", return_tensors="pt").to(dev)
    with torch.no_grad():
        logits = model(**inp).logits
    mask = (inp["input_ids"] == tok.mask_token_id).nonzero()[0, 1]
    top = logits[0, mask].topk(5)
    print("[bert] device:", dev, torch.cuda.get_device_name(0) if dev == "cuda" else "")
    print("[bert] logits:", tuple(logits.shape), "top5:", [tok.decode([i]) for i in top.indices.tolist()])

def mmoe():
    import numpy as np
    import tensorflow as tf
    model_dir = f"{MODELS}/din_mmoe/saved_model/1"
    FIELD_LENS = (157, 16, 16, 3)
    def make_row(seed):
        return ";".join(
            ",".join(str((i * (37 + k) + seed + k * 100) % 1000 + 1) for i in range(n))
            for k, n in enumerate(FIELD_LENS))
    tf.compat.v1.disable_eager_execution()
    graph = tf.Graph()
    with graph.as_default():
        sess = tf.compat.v1.Session()
        meta = tf.compat.v1.saved_model.loader.load(sess, [tf.saved_model.SERVING], model_dir)
        sig = meta.signature_def["serving_default"]
        in_name = sig.inputs["model_input"].name
        out_name = sig.outputs["model_output"].name
        rows = np.array([make_row(1 + i) for i in range(3)], dtype=object)
        out = sess.run(out_name, feed_dict={in_name: rows})
        print("[mmoe] tf", tf.__version__, "rows:", len(rows), "-> output", out.shape)
        print(out)

if which in ("qwen", "all"):
    qwen()
if which in ("bert", "all"):
    bert()
if which in ("mmoe", "all"):
    mmoe()
