#!/usr/bin/env python3
"""Fail when a sampled main panel moves relative to its window's fixed right edge.

The probe samples both AppKit layout and CA presentation geometry. It cannot prove
the absence of movement inside SwiftUI's private render subtree, so visual QA is
still required. Ignore event 1, which belongs to initial view/window attachment.
"""
import argparse
import json
import sys
from collections import defaultdict

parser = argparse.ArgumentParser()
parser.add_argument("trace", nargs="?", default="/private/tmp/ovo-animation-trace.jsonl")
parser.add_argument("--max-pixels", type=float, default=1.0)
args = parser.parse_args()
groups = defaultdict(list)
with open(args.trace) as source:
    for line in source:
        row = json.loads(line)
        if row["label"] == "main" and row["event"] > 1 and row["visible"]:
            groups[(row["pid"], row["event"], row["state"])].append(row)

if not groups:
    print("INCONCLUSIVE: no post-initialization main-panel selection samples")
    sys.exit(2)
failed = False
for (pid, event, state), samples in groups.items():
    metrics = {}
    for kind in ("layout", "presentation"):
        for dimension, expected in (("x", "expectedMainX"), ("width", "expectedMainWidth")):
            metrics[f"{kind}_{dimension}_max_pixels"] = max(
                abs(row[kind][dimension] - row[expected]) * row["scale"] for row in samples
            )
    calibration = max(row["layerCalibrationError"] * row["scale"] for row in samples)
    failed |= any(value > args.max_pixels for value in metrics.values())
    failed |= calibration > args.max_pixels
    print(json.dumps({
        "pid": pid, "event": event, "state": state, "samples": len(samples),
        **metrics, "layer_calibration_max_pixels": calibration,
        "presentation_samples": sum(row["presentationAvailable"] for row in samples),
        "result": "FAIL" if any(value > args.max_pixels for value in metrics.values()) or calibration > args.max_pixels else "PASS",
    }, ensure_ascii=False, sort_keys=True))
sys.exit(1 if failed else 0)
