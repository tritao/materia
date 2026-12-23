"""Sample the Intel i915 memory counters of an NKSCENE_REPEAT_DIR process."""
import csv
from pathlib import Path
import sys
import time


def sample(process):
    clients = {}
    for entry in (process / "fdinfo").iterdir():
        try:
            fields = dict(line.split(":", 1) for line in entry.read_text().splitlines() if ":" in line)
        except OSError:
            continue
        if fields.get("drm-driver", "").strip() != "i915" or "drm-resident-system0" not in fields:
            continue
        # The same client may appear on several file descriptors.
        clients[fields["drm-client-id"]] = (
            int(fields["drm-resident-system0"].split()[0]),
            int(fields["drm-engine-render"].split()[0]),
        )
    return clients


def record(pid, directory):
    process = Path("/proc", pid)
    frames = directory / "frames.csv"
    start = time.monotonic()
    with (directory / "driver.csv").open("x", newline="") as output:
        writer = csv.writer(output)
        writer.writerow(["seconds", "copies", "frame", "resident_kib", "gpu_busy_ns", "rss_kib"])
        while process.exists():
            try:
                lines = frames.read_text().splitlines() if frames.exists() else []
                last = lines[-1].split(",") if len(lines) > 1 else ["0", "", "", "-1"]
                clients = sample(process)
                rss = int((process / "status").read_text().split("VmRSS:")[1].split()[0])
                if clients:
                    writer.writerow([round(time.monotonic() - start, 3), last[0], last[3],
                                     sum(c[0] for c in clients.values()),
                                     sum(c[1] for c in clients.values()), rss])
                    output.flush()
            except (FileNotFoundError, ProcessLookupError, IndexError):
                pass
            time.sleep(.04)


if __name__ == "__main__":
    record(sys.argv[1], Path(sys.argv[2]))
