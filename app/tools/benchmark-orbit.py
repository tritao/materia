#!/usr/bin/env python3
"""Measure a fixed full-turn desktop orbit, including the ordinary UI frame path."""

import argparse
import collections
import csv
import hashlib
import importlib.util
import json
import math
from pathlib import Path
import shlex
import shutil
import statistics
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("haxeon_launch", ROOT / "tools/checks/haxeon_launch.py")
haxeon_launch = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(haxeon_launch)
DRAIN_FRAMES = 8  # Let the final measured GPU queries become ready without a blocking wait.
SLEEPING_DISPLAY_STATES = {"Off", "Standby", "Suspend"}


def display_sample():
    state = "unavailable"
    if shutil.which("xset"):
        try:
            result = subprocess.run(["xset", "q"], capture_output=True, text=True, timeout=2)
            for line in result.stdout.splitlines():
                if "Monitor is " in line:
                    state = line.split("Monitor is ", 1)[1].strip()
        except subprocess.TimeoutExpired:
            pass
    return {"atSeconds": time.time(), "state": state}


def records(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]


def inventory_summary(path):
    with path.open() as source:
        nodes = list(csv.DictReader(source, delimiter="\t"))
    visible = [node for node in nodes if node["hidden"] == "0"]
    return {
        "nodes": len(nodes), "shownNodes": len(visible),
        "shownGeometries": len({node["geometry"] for node in visible}),
        "shownMaterials": len({node["material"] for node in visible}),
        "shownGeometryMaterialPairs": len({(node["geometry"], node["material"]) for node in visible}),
        "largestMeshes": [dict(name=node["name"], triangles=int(node["triangles"]),
                               strokes=int(node["strokes"]), geometry=node["geometry"], material=node["material"])
                          for node in sorted(visible, key=lambda node: int(node["triangles"]), reverse=True)[:20]],
        "mostStrokes": [dict(name=node["name"], strokes=int(node["strokes"]))
                        for node in sorted(visible, key=lambda node: int(node["strokes"]), reverse=True)[:20]],
    }


def distribution(values):
    values = sorted(values)
    return {"mean": statistics.mean(values), "median": statistics.median(values),
            "p95": values[int((len(values) - 1) * .95)], "max": max(values)}


def pacing_summary(host, gpu, end):
    """Where each frame's interval went. `host` and `gpu` are the measured frames' records, `end` the next frame's start.

    Every value comes from one frame's own interval, so `sceneEndMs` and `afterSceneMs` add up to it. The phases the
    summary lists elsewhere run on two threads and overlap; their medians do not add up to an interval.
    """
    starts = [frame["startedAtSeconds"] for frame in host] + [end]
    intervals = [(b - a) * 1000 for a, b in zip(starts, starts[1:])]
    begins = [(sample["startedAtSeconds"] - start) * 1000 for sample, start in zip(gpu, starts)]
    ends = [begin + sample["prepareMilliseconds"] + sample["submitMilliseconds"] for begin, sample in zip(begins, gpu)]
    clock = [frame.get("presentationFrameId") for frame in host]
    ticks = ([int(b) - int(a) for a, b in zip(clock, clock[1:])] if all(value is not None for value in clock) else None)
    shown = [frame.get("presentedMonotonicSeconds") for frame in host]
    presented = ([(b - a) * 1000 for a, b in zip(shown, shown[1:])] if all(value is not None for value in shown) else None)
    return {
        "intervalMs": distribution(intervals),
        # From the callback until the render thread has submitted the scene; the UI's own drawing follows it.
        "sceneBeginMs": distribution(begins), "sceneEndMs": distribution(ends),
        "afterSceneMs": distribution([interval - done for interval, done in zip(intervals, ends)]),
        # Toolkit frames between this frame and the next that ran no callback: each one shows the old image again.
        "repeatedToolkitFrames": None if ticks is None else sum(max(0, tick - 1) for tick in ticks),
        # Null when the compositor gives no presentation times: the interval then is a callback rate, not a display rate.
        "presentedIntervalMs": None if presented is None else distribution(presented),
        # How many frames stayed on screen for each time. With vsync these are whole refreshes, and the mean is none of them.
        "presentedIntervalCounts": None if presented is None else {
            f"{interval:.1f}": times
            for interval, times in sorted(collections.Counter(round(value, 1) for value in presented).items())},
    }


def summarize(output, warmup, count):
    state = json.loads((output / "app-state.json").read_text())
    objects = state["scene"]["objects"]
    document = state.get("document", {})
    prefix = "hxd:" if str(document.get("path", "")).lower().endswith(".hxd") else "project:"
    if document.get("error") or not any(item["id"].startswith(prefix) for item in objects):
        raise RuntimeError("benchmark project did not load; inspect app-state.json and launch.log")
    inputs = state["perspective"]["benchmarkInputs"]
    gpu = records(output / "scene-timeline.jsonl")
    host = records(output / "frame-timeline.jsonl")
    # Loading can render many frames. The last N are the bounded ready capture;
    # each measured frame must contain an actual scene render, matched by wall time.
    window = host[-(warmup + count + DRAIN_FRAMES):]
    host = window[warmup:warmup + count]
    if len(window) < warmup + count + 1:
        raise RuntimeError("missing frame boundary after measured orbit")
    if len(host) != count:
        raise RuntimeError(f"expected {count} measured host frames, got {len(host)}")
    display_path = output / "display-timeline.jsonl"
    if display_path.exists():
        # Display samples are Unix times; the capture's frames are on the platform clock, read once beside the Unix time.
        clock = json.loads((output / "frame-metrics.json").read_text())["clock"]
        display = [sample | {"atSeconds": sample["atSeconds"] - clock["unixSeconds"] + clock["platformSeconds"]}
                   for sample in records(display_path)]
        start = host[0]["startedAtSeconds"]
        end = window[warmup + count]["startedAtSeconds"]
        for index, sample in enumerate(display):
            next_at = display[index + 1]["atSeconds"] if index + 1 < len(display) else float("inf")
            if sample["state"] in SLEEPING_DISPLAY_STATES and sample["atSeconds"] <= end and next_at >= start:
                raise RuntimeError("display entered DPMS power saving during the measured window; run is invalid")
    # The viewport renders only while the camera moves, so a lost drag otherwise shows up as missing scene samples.
    steps = [item for item in inputs if item["startedAtSeconds"] < window[warmup + count]["startedAtSeconds"]]
    lost = next((index for index, item in enumerate(steps) if not item["orbiting"]), None)
    if lost == 0:
        raise RuntimeError("scripted middle drag did not capture the perspective viewport")
    if lost is not None:
        raise RuntimeError(f"the scripted drag was cancelled after {lost} orbit steps, as happens when another window "
                           "takes the focus; run again and leave the editor's window focused")

    def orbit_input(index):
        start = window[index]["startedAtSeconds"]
        end = window[index + 1]["startedAtSeconds"]
        matches = [item for item in inputs if start <= item["startedAtSeconds"] < end]
        if len(matches) != 1:
            raise RuntimeError(f"host frame {window[index]['frame']} contains {len(matches)} orbit inputs")
        return matches[0]

    rows = []
    scenes = []
    for index, frame in enumerate(host, warmup):
        start = frame["startedAtSeconds"]
        # A queued frame step can start after CPU submission, before the next host tick.
        end = window[index + 1]["startedAtSeconds"]
        samples = [sample for sample in gpu if start <= sample["startedAtSeconds"] < end]
        if len(samples) != 1:
            raise RuntimeError(f"host frame {frame['frame']} contains {len(samples)} scene samples")
        sample = samples[0]
        # onFrameRendered records the completed setup timings and drives the NEXT view.
        input_sample = orbit_input(index - 1)
        setup = orbit_input(index)
        if sample["gpuMilliseconds"] is None:
            raise RuntimeError(f"missing GPU timer result for scene frame {sample['frame']}")
        if sample.get("readbackBytes") or sample.get("readbackMilliseconds"):
            raise RuntimeError(f"scene frame {sample['frame']} read pixels back during orbit")
        if "graphicsImageId" in sample and not sample["graphicsImageId"]:
            raise RuntimeError(f"scene frame {sample['frame']} has no GPU image")
        scenes.append(sample)
        rows.append(dict(
            presentationFrameId=frame.get("presentationFrameId"),
            presentedAtSeconds=frame.get("presentedMonotonicSeconds"),
            sceneStartedAtSeconds=sample["startedAtSeconds"],
            graphicsImageId=sample.get("graphicsImageId"), readbackBytes=sample.get("readbackBytes"),
            frame=frame["frame"], startedAtSeconds=start,
            cpuMs=frame["frameSeconds"] * 1000,
            inputMs=input_sample["inputMilliseconds"], yaw=input_sample["yaw"], pitch=input_sample["pitch"],
            viewSetupMs=setup["viewSetupMilliseconds"], planPrepareMs=setup["planPrepareMilliseconds"],
            uiSubmitMs=frame["applicationSubmitSeconds"] * 1000,
            customPaintMs=frame["customPaintSeconds"] * 1000,
            nativeUiRenderMs=frame["nativeRenderSeconds"] * 1000,
            gcMs=frame["frameGcSeconds"] * 1000,
            scenePrepareMs=sample["prepareMilliseconds"],
            sceneSubmitMs=sample["submitMilliseconds"],
            gpuMs=sample["gpuMilliseconds"],
            gpuPassMs=sample["gpuPassMilliseconds"],
            passWork=sample.get("passWork", {}),
            drawCalls=sample["drawCalls"], triangles=sample["triangles"],
            uploadBytes=sample["uploadBytes"],
            lodDrawCalls=sample.get("lodDrawCalls", 0), lodTrianglesSaved=sample.get("lodTrianglesSaved", 0),
        ))
    for previous, current in zip(rows, rows[1:]):
        if not math.isclose(current["yaw"] - previous["yaw"], math.pi / 180, abs_tol=1e-7):
            raise RuntimeError("camera did not advance by one degree per frame")
        if not math.isclose(current["pitch"], previous["pitch"], abs_tol=1e-7):
            raise RuntimeError("horizontal orbit changed the camera pitch")
    (output / "orbit-frames.jsonl").write_text("".join(json.dumps(row) + "\n" for row in rows))
    cadence = [(b["startedAtSeconds"] - a["startedAtSeconds"]) * 1000 for a, b in zip(rows, rows[1:])]
    summary = {"frames": len(rows), "warmupFrames": warmup,
               "fps": 1000 / statistics.mean(cadence),
               "cadenceMs": statistics.mean(cadence)}
    for name in ("cpuMs", "inputMs", "viewSetupMs", "planPrepareMs", "uiSubmitMs", "customPaintMs", "nativeUiRenderMs", "gcMs",
                 "scenePrepareMs", "sceneSubmitMs", "gpuMs",
                 "drawCalls", "triangles", "uploadBytes", "lodDrawCalls", "lodTrianglesSaved"):
        summary[name] = distribution([row[name] for row in rows])
    summary["pacing"] = pacing_summary(host, scenes, window[warmup + count]["startedAtSeconds"])
    # Older traces have no image identity or byte counters. Avoid inferring reuse from timing.
    images = [row["graphicsImageId"] for row in rows]
    summary["presentation"] = {
        "gpuImageFrames": sum(image is not None for image in images),
        "imageChanges": sum(a != b for a, b in zip(images, images[1:])) if all(images) else None,
        "readbackBytes": (sum(row["readbackBytes"] for row in rows)
                          if all(row["readbackBytes"] is not None for row in rows) else None),
    }
    summary["gpuPassMs"] = {}
    summary["passWork"] = {}
    for name in sorted(rows[0]["gpuPassMs"]):
        values = sorted(row["gpuPassMs"][name] for row in rows)
        summary["gpuPassMs"][name] = {"median": statistics.median(values),
                                         "p95": values[int((len(values) - 1) * .95)]}
    for name in sorted(rows[0]["passWork"]):
        summary["passWork"][name] = {
            metric: statistics.median(row["passWork"][name][metric] for row in rows)
            for metric in ("drawCalls", "triangles")}
    inventory = output / "scene-timeline.jsonl.inventory.tsv"
    if inventory.exists():
        summary["inventory"] = inventory_summary(inventory)
    (output / "orbit-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("frame,cpu_ms,gpu_ms,draw_calls,triangles,upload_bytes")
    for row in rows:
        print(f"{row['frame']},{row['cpuMs']:.3f},{row['gpuMs']:.3f},"
              f"{row['drawCalls']},{row['triangles']},{row['uploadBytes']}")
    print(json.dumps(summary, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--frames", type=int, default=360)
    parser.add_argument("--warmup", type=int, default=60)
    parser.add_argument("--msaa", type=int, choices=(1, 2, 4), default=4)
    parser.add_argument("--frame-object", help="frame a scene object before orbiting (for close-zoom checks)")
    parser.add_argument("--project", type=Path,
                        default=ROOT / "machines/flexspline-hobber/materia.project.hxon",
                        help="project to orbit (default: flexspline hobber)")
    parser.add_argument("--launcher", default="", help="optional command prefix, e.g. 'heavy-run --slots 4 --need 4G --'")
    parser.add_argument("--launch-plan", type=Path,
                        help="run the build this plan names (haxeon run --project app --launch-plan PLAN) instead of "
                             "building the app; a paired renderer variant is its own build and plan")
    parser.add_argument("--report-only", action="store_true")
    args = parser.parse_args()
    if args.frames < 2 or args.warmup < 1:
        parser.error("use at least two measured frames and one warmup frame")
    output = args.output.resolve()
    if not args.report_only:
        output.mkdir(parents=True, exist_ok=False)
        initial_display = display_sample()
        if initial_display["state"] in SLEEPING_DISPLAY_STATES:
            raise RuntimeError("display is in DPMS power saving; wake it before benchmarking (xset dpms force on)")
        (output / "tmp").mkdir()
        if args.launch_plan is not None:
            shutil.copyfile(args.launch_plan, output / "launch-plan.json")
            plan = haxeon_launch.read_launch_plan(output / "launch-plan.json")
        else:
            with (output / "build.log").open("w") as log:
                plan = haxeon_launch.launch_plan(ROOT / "app", log=log, keep=output / "launch-plan.json")
        environment = plan.environment()
        environment.update(NK_SCENE_GPU_TIMINGS=str(output / "scene-timeline.jsonl"),
                           NK_SCENE_GPU_TIMING_INTERVAL="1",
                           REFERENCE_EDITOR_WORKSPACE=str(output / "workspace.json"),
                           MATERIA_ROOT=str(ROOT), TMPDIR=str(output / "tmp"),
                           HAXEON_COMPILER_IDLE_SECONDS="1")
        command = shlex.split(args.launcher) + plan.command_line() + ["--orbit-benchmark",
                   "--perspective", "--width=1320", "--height=900", f"--msaa={args.msaa}",
                   f"--capture-dir={output}", f"--frames={args.frames + args.warmup + DRAIN_FRAMES}",
                   "--project=" + str(args.project.resolve())]
        if args.frame_object:
            command.append("--frame=" + args.frame_object)
        (output / "command.json").write_text(json.dumps(command, indent=2) + "\n")
        metadata = {"arguments": {key: str(value) if isinstance(value, Path) else value
                                  for key, value in vars(args).items()} | {"output": str(output), "project": str(args.project.resolve())},
                    "display": environment.get("DISPLAY"), "launchIdentity": plan.identity}
        for name, query in (("commit", ["git", "rev-parse", "HEAD"]),
                            ("haxeonCommit", ["git", "-C", "haxeon", "rev-parse", "HEAD"]),
                            ("gpu", ["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"])):
            if shutil.which(query[0]) is None:
                metadata[name] = None
                continue
            result = subprocess.run(query, cwd=ROOT, capture_output=True, text=True)
            metadata[name] = result.stdout.strip()
        (output / "environment.json").write_text(json.dumps(metadata, indent=2) + "\n")
        with (output / "launch.log").open("w") as log, (output / "display-timeline.jsonl").open("w") as display_log:
            with subprocess.Popen(command, cwd=plan.cwd, env=environment, stdout=log, stderr=subprocess.STDOUT) as process:
                while True:
                    display_log.write(json.dumps(display_sample()) + "\n")
                    display_log.flush()
                    try:
                        result = process.wait(timeout=1)
                        break
                    except subprocess.TimeoutExpired:
                        pass
            display_log.write(json.dumps(display_sample()) + "\n")
        if result:
            raise RuntimeError(f"editor exited {result}; see {output / 'launch.log'}")
        renderer = plan.library("libnativekit_scene_render.so")
        metadata["sceneRendererBinary"] = {"path": str(renderer), "sha256": hashlib.sha256(renderer.read_bytes()).hexdigest()}
        (output / "environment.json").write_text(json.dumps(metadata, indent=2) + "\n")
    summarize(output, args.warmup, args.frames)


if __name__ == "__main__":
    main()
