"""Compare a pair of full repeat benchmark directories, including all saved images."""
import csv
import json
from pathlib import Path
import math
import statistics
import sys


def compare(reference, trial):
    images = [f"{n}{suffix}" for n in (1, 10, 100) for suffix in ("", "-edited", "-restored")]
    for name in images + ["orbit", "zoom", "studio", "ao"]:
        file = name + ".ppm"
        if (reference / file).read_bytes() != (trial / file).read_bytes():
            raise ValueError(f"{file} differs")
    output = []
    audit = trial / "indirect.csv"
    indirect = audit.exists()
    if indirect:
        with audit.open() as source:
            rows = list(csv.DictReader(source))
        if [int(row["copies"]) for row in rows] != [1, 10, 100]:
            raise ValueError("Missing indirect command audit")
        for row in rows:
            if not (0 <= int(row["retained"]) <= int(row["instances"]) and
                    0 <= int(row["retained_triangles"]) <= int(row["triangles"])):
                raise ValueError("Invalid indirect draw counts")
    for copies in (1, 10, 100):
        phases = ["cold"] + ["redraw", "edit"] * 6
        if copies == 1:
            phases += ["orbit"] * 12 + ["zoom"] * 12 + ["studio", "ao"] * 6

        def read(directory):
            with (directory / f"{copies}.jsonl").open() as source:
                samples = sorted(map(json.loads, source), key=lambda s: s["frame"])
            if [r["frame"] for r in samples] != list(range(1, len(phases)+1)):
                raise ValueError(f"Incomplete frame sequence for {directory} at {copies}")
            return samples

        pairs = list(zip(phases, read(reference), read(trial)))
        if indirect:
            counts = next(r for r in rows if int(r["copies"]) == copies)
            if int(counts["triangles"]) != pairs[0][1]["passWork"]["surfaceEdges"]["triangles"]:
                raise ValueError(f"Indirect command audit disagrees with control at {copies}")
        for phase, a, b in pairs:
            if ("compact" in b["gpuPassMilliseconds"]) != indirect or "compact" in a["gpuPassMilliseconds"]:
                raise ValueError("Inconsistent compaction timings")
            if a["passWork"] != b["passWork"] or (not indirect and a["uploadBytes"] != b["uploadBytes"]):
                raise ValueError(f"Different work at {copies} frame {a['frame']}")
            if indirect and phase == "redraw" and b["uploadBytes"] != a["uploadBytes"]:
                raise ValueError(f"Unchanged redraw uploaded additional data at {copies}")
            for sample in (a, b):
                times = sample["gpuPassMilliseconds"]
                if (sample["gpuMilliseconds"] is None or "surfaceEdges" not in times or
                        not all(math.isfinite(v) and v >= 0 for v in times.values())):
                    raise ValueError(f"Invalid GPU timing at {copies} frame {a['frame']}")
            if "tileMask" in a["gpuPassMilliseconds"] or "tileMask" not in b["gpuPassMilliseconds"]:
                raise ValueError(f"Missing control or tile measurement at {copies} frame {a['frame']}")
        for phase in ["warm"] + list(dict.fromkeys(phases)):
            group = [(a, b) for label, a, b in pairs if label == phase or
                     (phase == "warm" and label in ("redraw", "edit"))]

            def median(metric):
                return round(statistics.median(metric(a, b) for a, b in group), 4)

            def edge(row):
                return row["gpuPassMilliseconds"]["surfaceEdges"]

            def mask(row):
                return row["gpuPassMilliseconds"]["tileMask"]

            def compact(row):
                return row["gpuPassMilliseconds"].get("compact", 0)

            output.append(dict(copies=copies, phase=phase, frames=len(group),
                               original_ms=median(lambda a, b: edge(a)),
                               mask_ms=median(lambda a, b: mask(b)),
                               compact_ms=median(lambda a, b: compact(b)),
                               extra_upload_bytes=median(lambda a, b: b["uploadBytes"] - a["uploadBytes"]),
                               edges_ms=median(lambda a, b: edge(b)),
                               combined_ms=median(lambda a, b: edge(b) + mask(b) + compact(b)),
                               paired_saving_ms=median(lambda a, b: edge(a) - edge(b) - mask(b) - compact(b)),
                               faster=sum(edge(a) > edge(b) + mask(b) + compact(b) for a, b in group),
                               original_gpu_ms=median(lambda a, b: a["gpuMilliseconds"]),
                               trial_gpu_ms=median(lambda a, b: b["gpuMilliseconds"])))
    return output


if __name__ == "__main__":
    rows = compare(*map(Path, sys.argv[1:]))
    writer = csv.DictWriter(sys.stdout, fieldnames=rows[0].keys())
    writer.writeheader()
    writer.writerows(rows)
