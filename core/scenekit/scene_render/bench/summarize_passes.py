"""Summarize NKSCENE_REPEAT_PASSES timings without adding overlapping clocks."""
import csv
import json
from pathlib import Path
from statistics import median
import sys


def summarize(directory):
    with (directory / "frames.csv").open() as source:
        frames = list(csv.DictReader(source))
    with (directory / "motion.csv").open() as source:
        motion = list(csv.DictReader(source))
    rows = []
    for copies in (1, 10, 100):
        with (directory / f"{copies}.jsonl").open() as source:
            samples = sorted(map(json.loads, source), key=lambda s: s["frame"])
        phases = ["cold"] + ["redraw", "edit"] * 6
        records = [r for r in frames if int(r["copies"]) == copies]
        if copies == 1:
            records.extend(motion)
            phases += ["orbit"] * 12 + ["zoom"] * 12 + ["studio", "ao"] * 6
        if [r["phase"] for r in records] != phases or [s["frame"] for s in samples] != list(range(1, len(phases)+1)):
            raise ValueError(f"Incomplete or duplicated timing run for {copies} copies")
        for phase in dict.fromkeys(phases):
            group = [(s,r) for s,r in zip(samples,records) if r["phase"] == phase]
            valid = [s for s,_ in group if s["gpuMilliseconds"] is not None]

            def gpu(key):
                values = [s["gpuPassMilliseconds"][key] for s in valid if key in s["gpuPassMilliseconds"]]
                return round(median(values), 3) if len(values) == len(group) else ""

            lighting = [s["lightingMilliseconds"] for s,_ in group if "lightingMilliseconds" in s]
            rows.append(dict(copies=copies, phase=phase, frames=len(group), gpu_samples=len(valid),
                             visibility_ms=gpu("aoSurfaces"), surfaces_ms=gpu("surfaces"),
                             edges_ms=gpu("surfaceEdges"), composite_ms=gpu("lineComposite"),
                             lighting_cpu_ms=round(median(lighting), 6) if len(lighting) == len(group) else "",
                             readback_ms=round(median(s["readbackMilliseconds"] for s,_ in group),3),
                             elapsed_ms=round(median(float(r.get("render_ms",r.get("elapsed_ms"))) for _,r in group),3),
                             max_upload_bytes=max(int(r["upload_bytes"]) for _,r in group)))
    return rows


if __name__ == "__main__":
    results = summarize(Path(sys.argv[1]))
    writer = csv.DictWriter(sys.stdout, fieldnames=results[0].keys())
    writer.writeheader()
    writer.writerows(results)
