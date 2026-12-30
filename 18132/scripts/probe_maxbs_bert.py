"""18132 BERT 单档最大 bs 探测：新进程跑一次（或 N 次）前向，OOM 退出码 3。

用法：
  PYTORCH_ALLOC_CONF=expandable_segments:True \
  /home/qch/venv-vllm/bin/python probe_maxbs_bert.py <seq> <batch> <iters>
iters=1 只判能否放下；iters=30 出吞吐。
"""
import json
import os
import statistics
import sys
import time

import torch
from transformers import BertForMaskedLM

MODEL = os.environ.get("BERT_MODEL", "/home/qch/models/bert-base-uncased")
seq = int(sys.argv[1])
b = int(sys.argv[2])
iters = int(sys.argv[3])

model = BertForMaskedLM.from_pretrained(MODEL).eval().cuda()
ids = torch.randint(0, 30522, (b, seq), device="cuda")
am = torch.ones(b, seq, device="cuda", dtype=torch.long)

try:
    lat = []
    with torch.inference_mode():
        model(input_ids=ids, attention_mask=am)
        torch.cuda.synchronize()
        for _ in range(3):
            model(input_ids=ids, attention_mask=am)
        torch.cuda.synchronize()
        for _ in range(iters):
            t0 = time.perf_counter_ns()
            model(input_ids=ids, attention_mask=am)
            torch.cuda.synchronize()
            lat.append((time.perf_counter_ns() - t0) / 1e6)
    peak = torch.cuda.max_memory_allocated() // 2**20
    if iters > 1:
        lat.sort()
        m = statistics.mean(lat)
        print(json.dumps({"seq": seq, "batch": b, "ok": True, "mean_ms": round(m, 2),
                          "p50_ms": round(statistics.median(lat), 2),
                          "p95_ms": round(lat[int(0.95 * (len(lat) - 1))], 2),
                          "rows_per_s": round(b * 1000.0 / m, 1),
                          "tok_per_s": round(b * seq * 1000.0 / m, 1),
                          "peak_MB": peak, "iters": iters}))
    else:
        print(json.dumps({"seq": seq, "batch": b, "ok": True, "peak_MB": peak}))
except torch.OutOfMemoryError:
    print(json.dumps({"seq": seq, "batch": b, "ok": False, "err": "OOM"}))
    sys.exit(3)
