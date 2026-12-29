#!/usr/bin/env python3
"""Matched AP9 editor captures; GPU cost is independent of X11 frame pacing.

Builds app/tests/performance/haxeon.toml and runs each capture from its launch plan (or from a plan given
with --launch-plan). Run from any working directory. The diagnostic switches affect only this process, and no project
is saved.
"""
import argparse
import bisect
import importlib.util
import json
from pathlib import Path
import statistics
import subprocess

ROOT = Path(__file__).resolve().parents[3]
_spec = importlib.util.spec_from_file_location("haxeon_launch", ROOT / "tools/checks/haxeon_launch.py")
haxeon_launch = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(haxeon_launch)
VIEWS = (
    ("socket", "see-inside", "machines/flexspline-hobber/build/socket-fixture/socket-fixture-assembled.mtrg"),
    ("gripper", "jaw-detail", "manufacturing/machine/examples/dh-gripper/build/pgc-custom-fingers.mtrg"),
)


FRAME_SYNC_SWITCH = "NK_X11_DISABLE_FRAME_SYNC"


def require_bypass(library):
    """Rejects a NativeKit that does not read the switch: it would pace every "bypass" capture normally."""
    if FRAME_SYNC_SWITCH.encode() not in library.read_bytes():
        raise RuntimeError(f"{library} does not implement {FRAME_SYNC_SWITCH}; run with --pacing normal")


def summarize(directory):
    lines = (directory / "run.log").read_text().splitlines()
    frames = [json.loads(line.removeprefix("section-drag-frame ")) for line in lines if line.startswith("section-drag-frame ")]
    summary = next(json.loads(line.removeprefix("section-drag ")) for line in lines if line.startswith("section-drag "))
    gpu = sorted((json.loads(line) for line in (directory / "gpu-timings.jsonl").read_text().splitlines()), key=lambda row: row["startedAtSeconds"])
    starts = [row["startedAtSeconds"] for row in gpu]
    measured = [gpu[bisect.bisect_right(starts, frame["sampledAtSeconds"]) - 1] for frame in frames]
    assert len(frames) == 60 and len({row["frame"] for row in measured}) == 60, "GPU/UI frame correspondence lost"
    assert all(row["gpuMilliseconds"] is not None for row in measured), "GPU timer results unavailable"
    camera=measured[0]["viewProjection"]
    assert all(row["viewProjection"] == camera for row in measured), "Camera moved during the measured sweep"
    expected_planes=0 if summary["mode"]=="none" else 1
    assert all(row["clipPlaneCount"]==expected_planes for row in measured), "Unexpected section state"
    summary["viewProjection"] = camera
    summary["gpuMeanMs"] = statistics.mean(row["gpuMilliseconds"] for row in measured)
    summary["gpuP95Ms"] = sorted(row["gpuMilliseconds"] for row in measured)[57]
    summary["prepareMeanMs"] = statistics.mean(row["prepareMilliseconds"] for row in measured)
    summary["rendererSubmitMeanMs"] = statistics.mean(row["submitMilliseconds"] for row in measured)
    passes = {key for row in measured for key in row["gpuPassMilliseconds"]}
    summary["gpuPassMeanMs"] = {key: statistics.mean(row["gpuPassMilliseconds"].get(key, 0) for row in measured) for key in sorted(passes)}
    (directory / "measured-gpu.json").write_text(json.dumps(measured, indent=2) + "\n")
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/presentation-ap9-baseline")
    parser.add_argument("--seconds", type=int, default=12)
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--example", choices=[row[0] for row in VIEWS])
    parser.add_argument("--pacing", choices=("normal", "bypass"))
    parser.add_argument("--mode", choices=("none", "caps", "contours"))
    parser.add_argument("--launch-plan", type=Path,
                        help="run the capture build this plan names instead of building it")
    options = parser.parse_args()
    options.output.mkdir(parents=True, exist_ok=True)
    if options.launch_plan is not None:
        plan = haxeon_launch.read_launch_plan(options.launch_plan)
    else:
        with (options.output / "build.log").open("w") as log:
            plan = haxeon_launch.launch_plan(ROOT / "app/tests/performance/haxeon.toml", log=log,
                                             keep=options.output / "launch-plan.json")
    if options.pacing != "normal":
        require_bypass(plan.library("libnativekit.so"))
    environment = plan.environment()
    environment["NK_SCENE_GPU_TIMING_INTERVAL"] = "1"
    summaries = []
    cameras = {}
    for repeat in range(options.repeat):
        for name, view, project in VIEWS:
            if options.example and name != options.example:
                continue
            for bypass in (False, True):
                if options.pacing and bypass != (options.pacing == "bypass"):
                    continue
                for mode in ("none", "caps", "contours"):
                    if options.mode and mode != options.mode:
                        continue
                    directory = options.output.resolve() / f"{repeat}-{name}-{'bypass' if bypass else 'normal'}-{mode}"
                    directory.mkdir(parents=True, exist_ok=True)
                    environment[FRAME_SYNC_SWITCH] = "1" if bypass else "0"
                    environment["NK_SCENE_GPU_TIMINGS"] = str(directory / "gpu-timings.jsonl")
                    (directory / "gpu-timings.jsonl").write_text("")
                    args = [*plan.command_line(), "--presentation-capture", f"--view={view}", f"--section-mode={mode}", "--section-drag=60", f"--project={ROOT / project}", f"--capture-dir={directory}", f"--capture-seconds={options.seconds}", "--msaa=4", "--reset-workspace", "--perspective", "--width=1800", "--height=900"]
                    for attempt in range(4):
                        directory.mkdir(parents=True,exist_ok=True)
                        (directory / "gpu-timings.jsonl").write_text("")
                        with (directory / "run.log").open("w") as log:
                            subprocess.run(args, cwd=plan.cwd, env=environment, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
                        try:
                            summary = dict(summarize(directory), example=name, bypass=bypass, repeat=repeat)
                            reference=cameras.setdefault(name,summary["viewProjection"])
                            assert summary["viewProjection"]==reference, "Camera differs from the matched baseline"
                            break
                        except AssertionError as error:
                            print(f"Rejecting {directory.name}: {error}",flush=True)
                            directory.rename(directory.with_name(directory.name+f"-rejected-{attempt}"))
                            if attempt==3:
                                raise
                    summaries.append(summary)
                    (options.output / "summary.json").write_text(json.dumps(summaries, indent=2) + "\n")
                    print(json.dumps(summary), flush=True)


if __name__ == "__main__":
    main()
