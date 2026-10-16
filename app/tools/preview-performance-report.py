#!/usr/bin/env python3
"""Summarize PREVIEW_DESKTOP capture logs without claiming full preview acceptance.

Use the normal desktop app with --simulate --capture-dir=PATH and redirect its
stdout to a log. Preparation is outside this trace. Each pause/reset starts a
separate playback segment. Frames measure rendering, not input latency.
"""
import argparse
import json
import math
from pathlib import Path

PREFIX = "PREVIEW_DESKTOP "


def number(record, key, line):
    value = record.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        raise ValueError(f"line {line}: {key} must be a finite nonnegative number")
    return value


def summarize(lines):
    segments = []
    samples = []

    def finish():
        if not samples:
            return
        last = samples[-1]
        wall = last["wallSeconds"]
        ratio = last["simulationSeconds"] / wall if wall else None
        # The trace counts its initial frame at time zero; it is not a frame interval.
        fps = (last["renderedFrames"] - 1) / wall if wall else None
        segments.append({
            "wall_seconds": wall,
            "simulation_seconds": last["simulationSeconds"],
            "playback_ratio": ratio,
            "rendered_frames": last["renderedFrames"],
            "frames_per_second": fps,
            "maximum_frame_gap_seconds": max(s["maximumFrameGapSeconds"] for s in samples),
            "last_mission": last.get("mission"),
            "last_state": last["state"],
            "sample_count": len(samples),
            "speed_within_five_percent": None if ratio is None else 0.95 <= ratio <= 1.05,
            "average_render_rate_at_least_30": None if fps is None else fps >= 30,
        })
        samples.clear()

    for line_number, line in enumerate(lines, 1):
        if not line.startswith(PREFIX):
            continue
        try:
            record = json.loads(line[len(PREFIX):])
        except json.JSONDecodeError as error:
            raise ValueError(f"line {line_number}: malformed desktop trace") from error
        if not isinstance(record, dict) or record.get("state") not in ("running", "stopped"):
            raise ValueError(f"line {line_number}: invalid trace state")
        for key in ("wallSeconds", "simulationSeconds", "renderedFrames", "maximumFrameGapSeconds"):
            number(record, key, line_number)
        if record["renderedFrames"] < 1 or record["renderedFrames"] % 1:
            raise ValueError(f"line {line_number}: renderedFrames must be a positive integer")
        if samples:
            previous = samples[-1]
            if record["wallSeconds"] < previous["wallSeconds"] or record["renderedFrames"] < previous["renderedFrames"]:
                finish()
            elif record["simulationSeconds"] < previous["simulationSeconds"]:
                raise ValueError(f"line {line_number}: simulation time decreased within a segment")
        samples.append(record)
        if record["state"] == "stopped":
            finish()
    finish()
    if not segments:
        raise ValueError("no PREVIEW_DESKTOP samples found")
    return {
        "schema_version": 1,
        "segments": segments,
        "acceptance": "unverified",
        "unmeasured": ["full uninterrupted cycle completion", "UI response latency",
                       "preparation duration", "physics and engineering equivalence"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--scene", required=True)
    parser.add_argument("--build", required=True, help="tested revision and build configuration")
    parser.add_argument("--backend", required=True)
    parser.add_argument("--display-state", required=True, help="awake, DPMS-off, virtual, or unknown")
    parser.add_argument("--load", required=True, help="concurrent workloads, or unknown for historical captures")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        with args.log.open() as stream:
            report = summarize(stream)
    except (OSError, ValueError) as error:
        parser.exit(2, f"preview report: {error}\n")
    report["capture"] = {key: getattr(args, key) for key in ("scene", "build", "backend", "display_state", "load")}
    report["capture"]["log"] = str(args.log)
    encoded = json.dumps(report, indent=2, allow_nan=False) + "\n"
    if args.output:
        args.output.write_text(encoded)
    else:
        print(encoded, end="")


if __name__ == "__main__":
    main()
