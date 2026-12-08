#!/usr/bin/env python3
"""Summarize pmu_result.json files of a run into one table.

Columns: case, duration(s), cycles, retired, inst, ipc, retiring,
frontend_bound, badspec, backend_bound.

    pmu_summary.py RUN_DIR [--csv OUT.csv]
"""
import argparse
import csv
import json
import sys
from pathlib import Path

COLS = ["case", "duration_s", "cycles", "retired", "inst", "ipc",
        "retiring", "frontend_bound", "badspec", "backend_bound"]


def load(run_dir: Path) -> list[dict]:
    rows = []
    for p in sorted(run_dir.glob("pmu_*.json")):
        if p.name == "pmu_result.json":
            continue
        d = json.loads(p.read_text())
        if "counts" not in d:
            print(f"skip {p.name}: not a pmu result file", file=sys.stderr)
            continue
        c = dict(zip(d["events"], d["counts"]))
        rows.append({
            "case": p.stem[len("pmu_"):],
            "duration_s": d["time_running_ns"] / 1e9,
            "cycles": c["cycles"],
            "retired": c["retired"],
            "inst": c["issued"],
            "ipc": d["ipc"],
            "retiring": d["topdown"]["retiring"],
            "frontend_bound": d["topdown"]["frontend_bound"],
            "badspec": d["topdown"]["bad_spec"],
            "backend_bound": d["topdown"]["backend_bound"],
            "_multiplexed": d.get("multiplexed", False),
        })
    return rows


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("run_dir", type=Path)
    ap.add_argument("--csv", type=Path)
    args = ap.parse_args()
    rows = load(args.run_dir)
    if not rows:
        print(f"no pmu_*.json under {args.run_dir}", file=sys.stderr)
        return 1
    w = max(len(r["case"]) for r in rows)
    w = max(w, len("case"))
    head = f"{'case':<{w}}  {'duration':>9}  {'cycles':>14}  {'retired':>14}  {'inst':>14}  {'ipc':>5}  {'retiring':>8}  {'frontend bound':>14}  {'badspec':>7}  {'backend bound':>13}"
    print(head)
    print("-" * len(head))
    for r in rows:
        print(f"{r['case']:<{w}}  {r['duration_s']:>9.2f}  {r['cycles']:>14,d}  {r['retired']:>14,d}  "
              f"{r['inst']:>14,d}  {r['ipc']:>5.3f}  {r['retiring']:>8.1%}  "
              f"{r['frontend_bound']:>14.1%}  {r['badspec']:>7.1%}  {r['backend_bound']:>13.1%}")
        if r["_multiplexed"]:
            print(f"{'':<{w}}  WARNING: counters were multiplexed; counts are scaled estimates")
    if args.csv:
        with args.csv.open("w", newline="") as f:
            wr = csv.DictWriter(f, fieldnames=COLS, extrasaction="ignore")
            wr.writeheader()
            for r in rows:
                wr.writerow({k: r[k] for k in COLS})
        print(f"csv: {args.csv}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
