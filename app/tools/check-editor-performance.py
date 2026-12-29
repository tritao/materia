#!/usr/bin/env python3
"""Run or inspect bounded editor captures for sustained performance regressions.

Two kinds of check:

  * leaks and growth (the default): a long tab-inspector run must not keep growing retained state or memory, and its frame
    p95 stays under a fixed bound;
  * budgets (`--budgets`): each scenario in app/tests/performance/budgets.json is run and its per-action medians must stay
    under the ceilings there. Time ceilings are generous because machines differ; allocation ceilings are tight because
    allocation depends on the code and not on the machine. `--measure` prints the measured values in the budget file's
    format, to set or update a budget after a deliberate change.
"""

import argparse
import importlib.util
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
PROFILE = ROOT / "app/tools/profile-editor.py"
MIB = 2**20
launch_spec = importlib.util.spec_from_file_location("haxeon_launch", ROOT / "tools/checks/haxeon_launch.py")
haxeon_launch = importlib.util.module_from_spec(launch_spec)
launch_spec.loader.exec_module(haxeon_launch)


def rows(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[int((len(ordered) - 1) * fraction)]


def nearest_rss(samples, timestamp):
    return min(samples, key=lambda row: abs(row["timeSeconds"] - timestamp))["rssBytes"]


def inspect_interaction(directory, cycles):
    frames = rows(directory / "frame-timeline.jsonl")
    actions = rows(directory / "actions.jsonl")
    retained = rows(directory / "retained.jsonl")
    memory = rows(directory / "memory.jsonl")
    state = json.loads((directory / "app-state.json").read_text())
    if len(frames) < cycles * 2 or len(retained) < 5 or len(memory) < 5:
        raise ValueError("interaction capture is incomplete")
    if sum(row.get("action") == "sensors" for row in actions) != cycles or \
            sum(row.get("action") == "hierarchy" for row in actions) != cycles:
        raise ValueError("interaction actions are incomplete")
    if not any(row.get("action") == "rename" for row in actions) or \
            not any(item.get("id") == "box" and item.get("label") == "Profile box"
                    for item in state["scene"]["objects"]):
        raise ValueError("inspector rename was not committed")
    if retained[-1]["cycle"] != cycles:
        raise ValueError("retained-state capture ended before the last cycle")

    warm = [row for row in retained if row["cycle"] >= 100]
    if len(warm) < 5:
        raise ValueError("at least 500 cycles are needed to measure sustained growth")
    checks = {
        "workspace listeners": lambda row: row["workspaceListeners"],
        "widget resources": lambda row: row["state"]["resources"],
        "widget state": lambda row: row["state"]["values"],
        "widget paths": lambda row: row["state"]["paths"],
        "style entries": lambda row: row["styles"]["styles"],
        "cached key paths": lambda row: row["keys"]["paths"],
    }
    failures = []
    for name, get_value in checks.items():
        values = [get_value(row) for row in warm]
        if max(values) != min(values):
            failures.append(f"{name} changed after warmup: {min(values)}..{max(values)}")
    if warm[-1]["workspaceListeners"] > 3:
        failures.append("workspace has more than three retained listeners")
    # Leaks show up as the counts above changing after warmup. This is only a sanity bound on the steady-state
    # count, which was 63 on 2026-09-29 and 148 on 2026-10-29, after the editor grew from 9 to 14 dock panels.
    if warm[-1]["state"]["resources"] > 200:
        failures.append("more than 200 widget resources remain mounted")

    action_times = {row["cycle"] + 1: row["timeSeconds"] for row in actions
                    if row.get("action") == "hierarchy"}
    checkpoints = list(range(100, cycles + 1, 100))
    rss = {cycle: nearest_rss(memory, action_times[cycle]) for cycle in checkpoints}
    # The heap grows to its collection threshold once and then holds. Since 2026-10-30 a cycle allocates far less, so that
    # step reaches past cycle 100 (only about three collections in 500 cycles) and the total is taken from cycle 200; the
    # window check below still covers 100 onwards and catches steady growth.
    growth_mib = (rss[cycles] - rss[200]) / MIB
    if growth_mib > 32:
        failures.append(f"RSS grew {growth_mib:.1f} MiB after warmup (limit 32 MiB)")
    windows = [(rss[end] - rss[end - 100]) / MIB for end in checkpoints[1:]]
    if any(left > 8 and right > 8 for left, right in zip(windows, windows[1:])):
        failures.append("RSS grew more than 8 MiB per 100 cycles in consecutive windows")

    p95_ms = percentile([row["frameSeconds"] * 1000 for row in frames], .95)
    if p95_ms > 30:
        failures.append(f"frame p95 is {p95_ms:.1f} ms (limit 30 ms)")
    return {"capture": str(directory), "cycles": cycles, "frameP95Ms": round(p95_ms, 2),
            "rssAfterWarmupMiB": round(growth_mib, 2),
            "rssWindowGrowthMiB": [round(value, 2) for value in windows],
            "workspaceListeners": warm[-1]["workspaceListeners"], "failures": failures}


def inspect_idle(directory, seconds):
    memory = rows(directory / "memory.jsonl")
    if len(memory) < 20 or memory[-1]["timeSeconds"] - memory[0]["timeSeconds"] < seconds - 1:
        raise ValueError("idle capture is incomplete")
    start = memory[0]["timeSeconds"]
    windows = []
    for offset in range(5, seconds - 4, 5):
        before = min(memory, key=lambda row: abs(row["timeSeconds"] - (start + offset)))
        after = min(memory, key=lambda row: abs(row["timeSeconds"] - (start + offset + 5)))
        windows.append({"cpuSeconds": after["cpuSeconds"] - before["cpuSeconds"],
                        "rssMiB": (after["rssBytes"] - before["rssBytes"]) / MIB})
    failures = []
    if any(a["cpuSeconds"] > 1.0 and b["cpuSeconds"] > 1.0
           for a, b in zip(windows, windows[1:])):
        failures.append("idle CPU exceeded 1 second per 5 seconds in consecutive windows")
    if any(a["rssMiB"] > 16 and b["rssMiB"] > 16
           for a, b in zip(windows, windows[1:])):
        failures.append("idle RSS grew more than 16 MiB per 5 seconds in consecutive windows")
    if not windows:
        raise ValueError("idle capture is too short for post-startup windows")
    return {"capture": str(directory), "seconds": seconds,
            "maxIdleCpuPer5s": round(max(row["cpuSeconds"] for row in windows), 2),
            "maxIdleRssGrowthPer5sMiB": round(max(row["rssMiB"] for row in windows), 2),
            "failures": failures}


def run(command):
    subprocess.run(command, cwd=ROOT, check=True)


def plan(project, directory):
    """Builds `project` once and keeps its launch plan in `directory`, for every run to start that build."""
    path = directory / f"{project.replace('/', '-')}.launch-plan.json"
    haxeon_launch.launch_plan(ROOT / project, keep=path)
    return path


BUDGETS = ROOT / "app/tests/performance/budgets.json"
RETENTION = ROOT / "app/tools/check-ui-retention.py"


def action_medians(directory):
    """Median frame time and allocation per action of a capture, skipping the setup, first (cold) and verification frames."""
    groups = {}
    for frame in rows(directory / "frame-timeline.jsonl"):
        action = frame.get("action") or "frames"
        if action.startswith(("setup", "initial", "verify")) or frame.get("cycle", 1) == 0:
            continue
        groups.setdefault(action, []).append(frame)
    medians = {}
    for action, frames in groups.items():
        times = [frame["frameSeconds"] * 1000 for frame in frames]
        allocations = [frame["allocatedBytes"] / 1024 for frame in frames if isinstance(frame.get("allocatedBytes"), (int, float))]
        medians[action] = {"frameMs": round(statistics.median(times), 2), "frames": len(frames)}
        if allocations:
            medians[action]["allocKiB"] = round(statistics.median(allocations), 1)
    # The interaction scenario measures each action's allocation itself, from input to the end of the frame, without the
    # harness's own records; its frames carry no per-frame allocation.
    interaction = directory / "interaction.json"
    if interaction.exists():
        for entry in json.loads(interaction.read_text()):
            if entry["action"] in medians:
                medians[entry["action"]]["allocKiB"] = round(entry["medianBytes"] / 1024, 1)
    return medians


def inspect_budget(name, directory, budget):
    """Each measured action is held to its own ceilings, or to the "*" ones where it has none."""
    measured = action_medians(directory)
    actions = budget["actions"]
    failures = [f"{name}: no frames for action {action}" for action in actions if action != "*" and action not in measured]
    for key, values in measured.items():
        ceilings = actions.get(key, actions.get("*"))
        if ceilings is None:
            continue
        for metric, ceiling in ceilings.items():
            value = values.get(metric)
            if value is not None and value > ceiling:
                failures.append(f"{name} {key}: {metric} {value} is over the budget {ceiling}")
    return {"scenario": name, "capture": str(directory), "measured": measured, "failures": failures}


def run_budgets(arguments, profile_plan):
    budgets = json.loads(BUDGETS.read_text())["scenarios"]
    results = []
    for name, budget in budgets.items():
        if arguments.scenario and name not in arguments.scenario:
            continue
        best = None
        for attempt in range(arguments.runs):
            capture = arguments.output_root / f"{name}-{attempt + 1}" if arguments.output_root else \
                ROOT / "app/build/profiles" / time.strftime(f"budget-{name}-%Y%m%d-%H%M%S-{attempt}")
            run([sys.executable, str(PROFILE), "--no-profile", "--launch-plan", str(profile_plan), "--scenario", name,
                 "--cycles", str(budget["cycles"]), "--output-dir", str(capture)])
            result = inspect_budget(name, capture, budget)
            # A noisy machine can push one run over a time ceiling; a real regression is over in every run.
            if best is None or len(result["failures"]) < len(best["failures"]):
                best = result
            if not result["failures"]:
                break
        results.append(best)
    return results


def check_budgets(args, profile_plan):
    """The per-scenario budgets, and the retention check they depend on, on the build `profile_plan` names."""
    results = run_budgets(args, profile_plan)
    for result in results:
        print(json.dumps(result if args.measure else {key: value for key, value in result.items() if key != "measured"},
                         sort_keys=True))
    failures = [failure for result in results for failure in result["failures"]]
    # Correctness of the same retention the budgets depend on: every frame compared with a fresh build.
    if not args.measure and not args.no_retention and \
            subprocess.run([sys.executable, str(RETENTION), "--launch-plan", str(profile_plan)],
                           cwd=ROOT).returncode != 0:
        failures.append("retained UI differs from a fresh build (see check-ui-retention.py above)")
    if failures and not args.measure:
        for failure in failures:
            print("  " + failure, file=sys.stderr)
        print(f"FAIL: {len(failures)} budget(s) exceeded", file=sys.stderr)
        return 1
    print("PASS: editor performance budgets")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cycles", type=int, default=500)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--idle-seconds", type=int, default=30)
    parser.add_argument("--headless-only", action="store_true",
                        help="skip the desktop idle check when no display server is available")
    parser.add_argument("--budgets", action="store_true", help="check the per-scenario budgets in app/tests/performance/budgets.json")
    parser.add_argument("--measure", action="store_true", help="with --budgets: print measured values instead of failing")
    parser.add_argument("--scenario", action="append", help="with --budgets: only these scenarios")
    parser.add_argument("--no-retention", action="store_true",
                        help="with --budgets: skip check-ui-retention.py (retained UI compared with fresh builds)")
    parser.add_argument("--output-root", type=Path)
    parser.add_argument("--capture", action="append", type=Path,
                        help="inspect an existing interaction capture; may be repeated")
    parser.add_argument("--idle-capture", type=Path, help="inspect an existing idle capture")
    args = parser.parse_args()
    if args.budgets:
        with tempfile.TemporaryDirectory(prefix="editor-budgets-") as plans:
            return check_budgets(args, plan("app/tests/performance", Path(plans)))
    if args.cycles < 500 or args.cycles % 100 or args.runs < 1 or args.idle_seconds < 15:
        parser.error("cycles must be a multiple of 100 and at least 500; runs >= 1; idle >= 15s")
    if not args.headless_only and not args.idle_capture and not args.capture and \
            not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        parser.error("desktop idle check requires a display; use --headless-only for CI")
    if args.capture:
        captures = [path.resolve() for path in args.capture]
        idle = args.idle_capture.resolve() if args.idle_capture else None
    else:
        root = (args.output_root or ROOT / "app/build/profiles" /
                time.strftime("gate-%Y%m%d-%H%M%S")).resolve()
        root.mkdir(parents=True, exist_ok=False)
        profile_plan = plan("app/tests/performance", root)
        editor_plan = None if args.headless_only else plan("app", root)
        captures = []
        for index in range(args.runs):
            capture = root / f"interaction-{index + 1}"
            run([sys.executable, str(PROFILE), "--launch-plan", str(profile_plan), "--no-profile",
                 "--scenario", "tab-inspector", "--cycles", str(args.cycles),
                 "--output-dir", str(capture)])
            captures.append(capture)
        idle = None
        if not args.headless_only:
            idle = root / "idle"
            run([sys.executable, str(PROFILE), "--launch-plan", str(editor_plan), "--no-profile",
                 "--idle-seconds", str(args.idle_seconds), "--output-dir", str(idle)])
    results = [inspect_interaction(path, args.cycles) for path in captures]
    if idle is not None:
        results.append(inspect_idle(idle, args.idle_seconds))
    failures = [failure for result in results for failure in result["failures"]]
    for result in results:
        print(json.dumps(result, sort_keys=True))
    if failures:
        print(f"FAIL: {len(failures)} editor performance regression(s)", file=sys.stderr)
        return 1
    print("PASS: editor performance captures")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"editor performance check failed: {error}", file=sys.stderr)
        sys.exit(1)
