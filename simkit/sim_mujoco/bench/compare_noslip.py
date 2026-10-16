#!/usr/bin/env python3
"""Compare JSONL from noslip_probe built with reference/factorized MuJoCo.

Both engines must include the same sparse-Y construction fix. The candidate
must enable MUJOCO_FACTORIZED_NOSLIP; the reference must leave it disabled.
This checks fixed-state solves, not integrated trajectories or throughput.
"""

import argparse
import itertools
import json
import math
from pathlib import Path


CONFIG = ("jacobian", "cone", "solver", "integrator", "noslip", "exact", "islands")
DOMAINS = (
    ("dense", "sparse"), ("pyramidal", "elliptic"), ("Newton", "CG", "PGS"),
    ("Euler", "RK4", "implicitfast", "discrete"), (0, 1, 8), (False, True),
    (False, True),
)
OUTPUTS = ("qacc", "constraintForce", "rowForce")


def read(path, states, factorized):
    records = {}
    with Path(path).open() as stream:
        for line in stream:
            row = json.loads(line)
            key = tuple(row[field] for field in CONFIG) + (row["sample"],)
            if key in records:
                raise ValueError(f"Duplicate state: {key}")
            expected_ar = row["solver"] == "PGS" or (row["noslip"] > 0 and not factorized)
            if row["hasAR"] != expected_ar:
                raise ValueError(f"Unexpected constraint matrix allocation: {key}")
            for field in ("qpos", "qvel") + OUTPUTS:
                expected_size = row["nefc"] if field == "rowForce" else row["nv"]
                if field == "qpos":
                    expected_size = 14  # two free joints
                if len(row[field]) != expected_size or not all(
                    isinstance(x, (int, float)) and math.isfinite(x) for x in row[field]
                ):
                    raise ValueError(f"Invalid {field}: {key}")
            expected_islands = 2 if row["islands"] else 0
            if row["nv"] != 12 or row["ncon"] != 8 or row["nisland"] != expected_islands:
                raise ValueError(f"Expected two contacting free bodies: {key}")
            records[key] = row
    expected = set(itertools.product(*DOMAINS, range(states)))
    if set(records) != expected:
        raise ValueError(f"Incomplete matrix: {len(records)} states; expected {len(expected)}")
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference")
    parser.add_argument("candidate")
    parser.add_argument("--states", type=int, default=16, choices=range(1, 257))
    parser.add_argument("--atol", type=float, default=1e-9)
    parser.add_argument("--rtol", type=float, default=1e-9)
    args = parser.parse_args()
    if not all(math.isfinite(x) and x > 0 for x in (args.atol, args.rtol)):
        parser.error("Tolerances must be finite and positive")
    reference = read(args.reference, args.states, False)
    candidate = read(args.candidate, args.states, True)
    worst = {field: {"absolute": 0, "toleranceRatio": 0} for field in OUTPUTS}
    failed = 0
    examples = []
    for key, left in reference.items():
        right = candidate[key]
        for field in CONFIG + ("sample", "nv", "nefc", "ncon", "nisland", "qpos", "qvel"):
            if left[field] != right[field]:
                raise ValueError(f"Different solve inputs/structure at {key}: {field}")
        for field in OUTPUTS:
            for index, (a, b) in enumerate(zip(left[field], right[field])):
                delta = abs(a-b)
                ratio = delta / (args.atol + args.rtol * max(abs(a), abs(b)))
                worst[field]["absolute"] = max(worst[field]["absolute"], delta)
                worst[field]["toleranceRatio"] = max(worst[field]["toleranceRatio"], ratio)
                if ratio > 1:
                    failed += 1
                    if len(examples) < 8:
                        examples.append({"state": key, "field": field, "index": index,
                                         "reference": a, "candidate": b, "toleranceRatio": ratio})
    print(json.dumps({"states": len(reference), "atol": args.atol, "rtol": args.rtol,
                      "failedValues": failed, "worst": worst, "examples": examples}, indent=2))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
