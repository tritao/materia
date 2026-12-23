"""Join the T2 navigation trace and GPU profiler by frame, reporting phase medians."""
import csv
import json
import math
from pathlib import Path
import statistics
import sys


def report(directory):
    with (directory / "navigation.csv").open() as source:
        rows = list(csv.DictReader(source))
    with (directory / "100.jsonl").open() as source:
        samples = sorted(map(json.loads, source), key=lambda s: s["frame"])
    phases = dict(cold=1, site=4, zoom=12, orbit=12, room=12, room_short=12, detail=12)
    expected = [(phase, i + (phase != "cold")) for phase, count in phases.items() for i in range(count)]
    if [(r["phase"], int(r["step"])) for r in rows] != expected or len(samples) != len(rows):
        raise ValueError("Missing or repeated navigation samples")
    total = int(rows[0]["total"])
    groups = {name: [] for name in phases}
    for i, (row, gpu) in enumerate(zip(rows, samples), 1):
        if int(row["frame"]) != i or gpu["frame"] != i:
            raise ValueError(f"Unmatched frame {i}")
        visible = int(row["visible"])
        if (total != int(row["total"]) or not 0 < visible <= total or
                int(row["culled"]) + visible != total or gpu["gpuMilliseconds"] is None):
            raise ValueError(f"Invalid visibility or missing GPU timing at frame {i}")
        refresh = float(row["refresh_ms"])
        capture = float(row["capture_ms"])
        device = int(row.get("gpu_visibility", 0))
        readback = int(row.get("visibility_bytes", 0))
        if (device not in (0, 1) or (device and readback) or
                bool(device or readback) != ("visibility" in gpu["gpuPassMilliseconds"])):
            raise ValueError(f"Inconsistent visibility pass at frame {i}")
        values = dict(visible=visible, culled_pct=100*(1-visible/total),
                      buffer_bytes=int(row.get("buffer_bytes", 0)),
                      candidates=int(row["candidates"]), changed=int(row["patched"]),
                      batches=int(row["rebuilt_batches"]), draws=gpu["drawCalls"],
                      triangles=gpu["triangles"], upload_bytes=gpu["uploadBytes"],
                      refresh_ms=refresh, sync_ms=gpu["synchronizeMilliseconds"],
                      prepass_test=int(row.get("prepass_test", 0)),
                      prepass_rejected=int(row.get("prepass_rejected", 0)),
                      covered_tiles=int(row.get("covered_tiles", 0)),
                      prepass_cpu_ms=float(row.get("prepass_cpu_ms", 0)),
                      prepass_ms=gpu["gpuPassMilliseconds"]["aoSurfaces"],
                      prepass_triangles=gpu["passWork"]["aoSurfaces"]["triangles"],
                      hidden_surfaces=int(row.get("hidden_surfaces", 0)),
                      surface_triangles=gpu["passWork"].get("surfaces", {}).get("triangles", 0),
                      surface_ms=gpu["gpuPassMilliseconds"].get("surfaces", 0),
                      gpu_visibility=device,
                      hidden_strokes=int(row.get("hidden_strokes", 0)),
                      empty_groups=int(row.get("empty_groups", 0)),
                      visibility_bytes=readback,
                      visibility_ms=gpu["gpuPassMilliseconds"].get("visibility", 0),
                      edge_triangles=gpu["passWork"].get("surfaceEdges", {}).get("triangles", 0),
                      edges_ms=gpu["gpuPassMilliseconds"].get("surfaceEdges", 0),
                      gpu_ms=gpu["gpuMilliseconds"], capture_ms=capture, total_ms=refresh+capture)
        if not all(math.isfinite(x) and x >= 0 for x in values.values()):
            raise ValueError(f"Invalid timing or work at frame {i}")
        groups[row["phase"]].append(values)
    for name in ("cold", "zoom", "orbit", "room", "room_short", "detail"):
        if not (directory / f"{name}.ppm").is_file():
            raise ValueError(f"Missing {name} image")
    if min(v["visible"] for v in groups["site"]) != total or max(
            v["visible"] for v in groups["detail"]) >= total:
        raise ValueError("Camera path did not exercise culling")
    with (directory / "room_comparison.csv").open() as source:
        comparisons = list(csv.DictReader(source))
    if [int(r["step"]) for r in comparisons] != list(range(1, 13)):
        raise ValueError("Missing or repeated room comparisons")
    for r in comparisons:
        if not (0 <= int(r["changed_over_8"]) <= int(r["changed_rgb"]) <= int(r["pixels"]) == 960*720):
            raise ValueError("Invalid room pixel comparison")
    result = []
    for phase, group in groups.items():
        # Report the transition separately from continued motion within a phase.
        if len(group) == 12:
            result.append(dict(phase=phase + "_entry", frames=1,
                               **{k: round(v, 3) for k, v in group[0].items()}))
            group = group[1:]
        result.append(dict(phase=phase, frames=len(group), **{
            key: round(statistics.median(v[key] for v in group), 3) for key in group[0]}))
    return result


def compare(directory, gather=False, edits=False):
    control = directory / "control"
    gather = gather or edits
    before, after = report(control), report(directory)
    prepass = any(r["prepass_test"] for r in after)
    camera = prepass and any(r["prepass_test"] for r in before)
    if gather and not camera:
        raise ValueError("Gather comparison requires paired camera captures")

    def camera_path(path):
        with (path / "100.jsonl").open() as source:
            return {r["frame"]: (r["viewProjection"], r["triangles"] if camera else None,
                                 r["drawCalls"] if gather else None)
                    for r in map(json.loads, source)}

    if camera_path(control) != camera_path(directory):
        raise ValueError("Mismatched projections, triangle totals or gather draw counts")
    if edits:
        baseline, moved, restored = [(directory / f"{i}.rgba").read_bytes() for i in (2, 3, 4)]
        if baseline == moved or baseline != restored:
            raise ValueError("Site edit must visibly move a part and restore the original frame")
        with (directory / "100.jsonl").open() as source:
            uploads = {r["frame"]: r["uploadBytes"] for r in map(json.loads, source)}
        if any(uploads[i] != 96 for i in (3, 4)):
            raise ValueError("A single transform should upload one 96-byte instance record")
        if not after[0]["buffer_bytes"] or not before[0]["buffer_bytes"]:
            raise ValueError("Missing live GPU buffer measurements")
        if after[-1]["buffer_bytes"] >= after[0]["buffer_bytes"]:
            raise ValueError("Draw buffer failed to shrink during close inspection")
        # A second full vertex stream alongside standard instance pages
        # would exceed one extra record per part even before index storage.
        overhead = after[0]["buffer_bytes"] - before[0]["buffer_bytes"]
        if overhead >= 96 * after[0]["visible"]:
            raise ValueError("Full-site gather still reserves duplicate instance pages")
    with (directory / "navigation.csv").open() as a, (control / "navigation.csv").open() as b:
        for trial, original in zip(csv.DictReader(a), csv.DictReader(b)):
            frame = trial["frame"]
            file = frame + ".rgba"
            image = (control / file).read_bytes()
            if len(image) != 960*720*4 or image != (directory / file).read_bytes():
                raise ValueError(f"Different or incomplete RGBA capture at frame {frame}")
            if any(trial[k] != original[k] for k in ("visible", "culled", "total", "phase", "step")):
                raise ValueError(f"Different scene or camera path at frame {frame}")
            active = trial["phase"] in ("room", "room_short")
            readback = bool(int(trial["visibility_bytes"]))
            device = bool(int(trial.get("gpu_visibility", 0)))
            if prepass:
                if gather and trial["candidates"] != original["candidates"]:
                    raise ValueError(f"Gather changed culling at frame {frame}")
                if camera and any(trial[k] != original[k] for k in ("patched", "plan_rebuilt", "prepass_rejected")):
                    raise ValueError(f"Different camera update at frame {frame}")
                if (active != bool(int(trial["prepass_test"])) or (camera and active) != bool(int(original["prepass_test"]))
                        or device or trial["visibility_bytes"] != original["visibility_bytes"]
                        or trial["hidden_strokes"] != original["hidden_strokes"]
                        or trial["hidden_surfaces"] != original["hidden_surfaces"]):
                    raise ValueError(f"Unexpected prepass mode at frame {frame}")
                if active:
                    name = frame + ".prepass"
                    expected = (control / name).read_bytes()
                    if len(expected) != 960*720*12 or expected != (directory / name).read_bytes():
                        raise ValueError(f"Different or incomplete prepass at frame {frame}")
                continue
            if active != (device or readback) or int(original["visibility_bytes"]):
                raise ValueError(f"Unexpected visibility readback at frame {frame}")
    output = []
    for a, b in zip(before, after):
        if b["prepass_triangles"] > a["prepass_triangles"]:
            raise ValueError("Additional prepass geometry")
        if (prepass or b["gpu_visibility"]) and any(b[k] != a[k] for k in ("edge_triangles", "surface_triangles")):
            raise ValueError("Unexpected change in downstream work")
        if b["surface_triangles"] > a["surface_triangles"]:
            raise ValueError("Unexpected additional surface work")
        if b["edge_triangles"] > a["edge_triangles"]:
            raise ValueError("Unexpected additional edge work")
        row = dict(phase=b["phase"], frames=b["frames"], hidden_strokes=b["hidden_strokes"],
                   hidden_surfaces=b["hidden_surfaces"], gpu_visibility=b["gpu_visibility"],
                   empty_groups=b["empty_groups"], visibility_bytes=b["visibility_bytes"])
        if prepass:
            row.update(prepass_rejected=b["prepass_rejected"], covered_tiles=b["covered_tiles"],
                       prepass_cpu_ms=b["prepass_cpu_ms"])
        if camera:
            if a["prepass_triangles"] != b["prepass_triangles"]:
                raise ValueError("Camera-only change modified prepass work")
            for key in ("candidates", "refresh_ms", "sync_ms", "upload_bytes", "buffer_bytes", "draws"):
                row["original_"+key], row["trial_"+key] = a[key], b[key]
        for k in ("prepass_triangles", "prepass_ms", "surface_triangles", "surface_ms", "edge_triangles", "edges_ms", "gpu_ms", "capture_ms", "total_ms"):
            row["original_"+k], row["trial_"+k] = a[k], b[k]
        output.append(row)
    if gather:
        for phase in ("zoom", "orbit", "room"):
            if not any(r["phase"] == phase and r["trial_upload_bytes"] < r["original_upload_bytes"]
                       for r in output):
                raise ValueError(f"No gather upload savings during {phase}")
    elif camera:
        if not any(r["phase"] == "room" and r["trial_candidates"] < r["original_candidates"]
                   and r["trial_upload_bytes"] <= r["original_upload_bytes"] for r in output):
            raise ValueError("No incremental camera savings in the full-range room")
    elif prepass:
        if not any(r["phase"] == "room" and r["trial_prepass_triangles"] < r["original_prepass_triangles"]
                   and r["prepass_rejected"] > 0 for r in output):
            raise ValueError("No prepass reduction in the full-range room")
    elif not any(r["phase"] == "room" and (r["hidden_strokes"] > 0 or r["gpu_visibility"]) for r in output):
        raise ValueError("Interior pan exercised no stroke rejection")
    return output


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--gather", action="store_true", help="Require unchanged draws and lower instance uploads")
    parser.add_argument("--edits", action="store_true", help="Check gather and incremental model edits")
    args = parser.parse_args()
    path = args.directory
    paired = args.gather or args.edits or (path / "control").is_dir()
    result = compare(path, args.gather, args.edits) if paired else report(path)
    writer = csv.DictWriter(sys.stdout, fieldnames=result[0].keys())
    writer.writeheader()
    writer.writerows(result)
