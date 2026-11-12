#!/usr/bin/env python3
"""Capture calibrated, isolated action windows from an already built headless module."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
spec = importlib.util.spec_from_file_location("census", HERE / "analyze-calibrated-census.py")
census = importlib.util.module_from_spec(spec)
spec.loader.exec_module(census)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", type=Path)
    parser.add_argument("action", nargs="+")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    module = args.module.resolve(strict=True)
    digest = hashlib.sha256(module.read_bytes()).hexdigest()
    native = sorted({str(p.parent) for p in (ROOT / "app/build/host/native").rglob("*.so")})
    env = os.environ.copy()
    env.update(MATERIA_INSTALL_ROOT=str(ROOT), LD_LIBRARY_PATH=os.pathsep.join(
        [str(ROOT / "haxeon/out"), *native, env.get("LD_LIBRARY_PATH", "")]))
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
                result = subprocess.run([str(ROOT / "haxeon/scripts/hl"), str(module), str(capture), "3", scenario],
                                        cwd=ROOT / "app", env=env, stdout=stream, stderr=subprocess.STDOUT)
            if result.returncode:
                raise RuntimeError(f"{action}: exit {result.returncode}\n{log.read_text()[-4000:]}")
            row = census.analyze(capture / "window.json")
            row.pop("stacks")
            row.update(action=action, moduleSHA256=digest, scenario=scenario,
                       verifyRetention=env.get("HAXEON_UI_VERIFY_RETENTION"))
            results.append(row)
            print(f"{action}: {row['objects']} objects, {row['bytes']} bytes", flush=True)
    args.output.write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
