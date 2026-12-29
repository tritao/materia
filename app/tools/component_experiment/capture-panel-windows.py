#!/usr/bin/env python3
"""Capture calibrated, isolated action windows from an already built headless module."""
import argparse
import hashlib
import importlib.util
import json
import os
import shutil
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
spec = importlib.util.spec_from_file_location("census", HERE / "analyze-calibrated-census.py")
census = importlib.util.module_from_spec(spec)
spec.loader.exec_module(census)
launch_spec = importlib.util.spec_from_file_location("haxeon_launch", ROOT / "tools/checks/haxeon_launch.py")
haxeon_launch = importlib.util.module_from_spec(launch_spec)
launch_spec.loader.exec_module(haxeon_launch)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", type=Path, help="a headless module built from --project")
    parser.add_argument("action", nargs="+")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--project", type=Path, default=ROOT / "app/tests/performance",
                        help="the project the module was built from, whose native libraries it loads")
    parser.add_argument("--include-stacks", action="store_true",
                        help="keep per-stack attribution in the calibrated report")
    args = parser.parse_args()
    module = args.module.resolve(strict=True)
    digest = hashlib.sha256(module.read_bytes()).hexdigest()
    plan = haxeon_launch.launch_plan(args.project)
    env = plan.environment()
    env["MATERIA_ROOT"] = str(ROOT)
    for key in ("DISPLAY", "WAYLAND_DISPLAY", "MATERIA_ALLOC_CENSUS"):
        env.pop(key, None)
    results = []
    for action in args.action:
        with tempfile.TemporaryDirectory(prefix="haxeon-component-window-", dir=os.environ.get("TMPDIR")) as temporary:
            capture = Path(temporary)
            env["MATERIA_ACTION_CENSUS"] = action
            env["MATERIA_ACTION_CENSUS_OUT"] = str(capture / "window.json")
            scenario = "component-panels" if action.startswith(("cnc-", "telemetry-step")) else (
                "selection-stress" if action == "selection" else
                "tab-matrix" if "->" in action else "interaction")
            log = capture / "launch.log"
            with log.open("w") as stream:
                result = subprocess.run(plan.with_module(module) + [str(capture), "3", scenario],
                                        cwd=ROOT / "app", env=env, stdout=stream, stderr=subprocess.STDOUT)
            try:
                if result.returncode:
                    raise RuntimeError(f"{action}: exit {result.returncode}\n{log.read_text()[-4000:]}")
                row = census.analyze(capture / "window.json")
            except Exception as error:
                # Keep the original evidence when extraction fails; a successful retry
                # must never silently replace an unexplained accounting failure.
                failed_root = args.output.parent / (args.output.stem + ".failed")
                failed_root.mkdir(parents=True, exist_ok=True)
                failed = Path(tempfile.mkdtemp(prefix=action.replace(os.sep, "_") + "-", dir=failed_root))
                for name in ("window.json", "launch.log"):
                    source = capture / name
                    if source.is_file():
                        shutil.copyfile(source, failed / name)
                (failed / "failure.json").write_text(json.dumps({
                    "action": action, "moduleSHA256": digest, "scenario": scenario,
                    "exit": result.returncode, "exception": repr(error), "accepted": False,
                }, indent=2) + "\n")
                print(f"Failed capture preserved at {failed}", flush=True)
                raise
            if not args.include_stacks:
                row.pop("stacks")
            row.update(action=action, moduleSHA256=digest, scenario=scenario,
                       verifyRetention=env.get("HAXEON_UI_VERIFY_RETENTION"))
            results.append(row)
            print(f"{action}: {row['objects']} objects, {row['bytes']} bytes", flush=True)
    args.output.write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
