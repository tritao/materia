#!/usr/bin/env python3
"""Measure one fidelity-baseline case inside the caller's heavy-run guard (Linux)."""

import argparse
import datetime
import json
import os
import pathlib
import subprocess
import tempfile


def enclosing_cgroup_memory():
    """Describe the enclosing v2 scope, including detached compiler servers."""
    try:
        for line in pathlib.Path("/proc/self/cgroup").read_text().splitlines():
            hierarchy, controllers, name = line.split(":", 2)
            if hierarchy != "0" or controllers:
                continue
            directory = pathlib.Path("/sys/fs/cgroup") / name.lstrip("/")
            peak = int((directory / "memory.peak").read_text())
            limit = (directory / "memory.max").read_text().strip()
            events = dict(line.split() for line in (directory / "memory.events").read_text().splitlines())
            return {
                "scope": directory.name,
                "peakBytes": peak,
                "limitBytes": None if limit == "max" else int(limit),
                "oomKills": int(events.get("oom_kill", "0")),
            }
    except (OSError, ValueError):
        pass
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", required=True)
    parser.add_argument("--case", required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("a command is required after --")
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    dirty = bool(subprocess.check_output(["git", "diff", "HEAD", "--name-only"]))
    with tempfile.TemporaryDirectory(prefix="fidelity-") as directory:
        metrics = pathlib.Path(directory) / "time.json"
        result = subprocess.run([
            "/usr/bin/time", "--quiet", "-o", str(metrics), "-f",
            '{"wallSeconds":%e,"userSeconds":%U,"systemSeconds":%S,"peakRssKiB":%M}',
            "--", *command,
        ], env={**os.environ, "LC_ALL": "C"})
        measurement = json.loads(metrics.read_text())
    record = {
        "schema": 1,
        "suite": args.suite,
        "case": args.case,
        "head": head,
        "trackedChanges": dirty,
        "recordedUtc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "command": command,
        "exitCode": result.returncode,
        "enclosingCgroupMemory": enclosing_cgroup_memory(),
        **measurement,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(record, indent=2) + "\n")
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
