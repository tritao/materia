"""Check and summarize a complete NKSCENE_REPEAT_DIR capture."""
import csv
from pathlib import Path
from statistics import median
import sys


def summarize(path):
    with (path / "frames.csv").open() as source:
        rows = list(csv.DictReader(source))
    if len(rows) != 39:
        raise ValueError(f"Expected 39 frames, found {len(rows)}")
    samples = []
    if (path / "driver.csv").is_file():
        with (path / "driver.csv").open() as source:
            samples = list(csv.DictReader(source))
    output = []
    for copies in (1, 10, 100):
        subset = [r for r in rows if int(r["copies"]) == copies]
        phases = ["cold"] + ["redraw", "edit"] * 6
        if [r["phase"] for r in subset] != phases or [int(r["frame"]) for r in subset] != list(range(13)):
            raise ValueError(f"Incomplete frame sequence for {copies} copies")
        for r in subset:
            for field in ("items", "source_triangles"):
                if int(r[field]) != copies * int(rows[0][field]):
                    raise ValueError(f"Unexpected {field} for {copies} copies")
            if int(r["draws"]) <= 0 or int(r["buffers"]) <= 0:
                raise ValueError("Missing rendering data")
        cold = subset[0]
        redraw = subset[1::2]
        edits = subset[2::2]
        # Samples use the last completed frame. Exclude the last interval
        # because it includes teardown and initialization of the next case.
        resident = [int(s["resident_kib"]) for s in samples
                    if int(s["copies"]) == copies and 0 <= int(s["frame"]) < 12]

        def mid(group, field):
            return round(median(float(r[field]) for r in group), 3)
        output.append(dict(
            copies=copies, items=cold["items"], source_triangles=cold["source_triangles"],
            setup_ms=cold["setup_ms"], cold_ms=cold["render_ms"], redraw_ms=mid(redraw, "render_ms"),
            draws=mid(redraw, "draws"), buffers=mid(redraw, "buffers"),
            buffer_mib=round(mid(redraw, "buffer_bytes") / 2**20, 2),
            driver_resident_mib=round(median(resident) / 1024, 2) if resident else "",
            edit_ms=mid(edits, "edit_ms"),
            edit_to_pixels_ms=round(median(float(r["edit_ms"]) + float(r["render_ms"]) for r in edits), 3),
            redraw_upload_bytes=mid(redraw, "upload_bytes"), edit_upload_bytes=mid(edits, "upload_bytes")))
    return output


if __name__ == "__main__":
    results = summarize(Path(sys.argv[1]))
    writer = csv.DictWriter(sys.stdout, fieldnames=results[0].keys())
    writer.writeheader()
    writer.writerows(results)
