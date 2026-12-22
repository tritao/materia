#!/usr/bin/env python3
"""Compile every Haxe target in the repository and report the ones that do not build.

A compiler change (a new rule, a changed default) can break code that nothing in the compiler's own tests compiles, and
the breakage only shows up when somebody builds that kit. This builds all of them:

  * every tracked Haxeon project: each haxeon.toml and haxeon.<variant>.toml, and every manifest a Materia project file
    (materia.project.toml, materia.<variant>.project.toml) builds its entrypoints from, with
    `haxeon build --compiler-only`, and
  * the commands listed in tools/compile-sweep.json, for targets that are built by a script and have no project file
    (the UIKit showcase, the simulation binding checks).

Some projects compile only once a generated source exists (reference-arms' asset location). A `setup` step in
tools/compile-sweep.json names the command that writes it and the targets it comes `before` (name prefixes); it runs
once, from the repository root, before any of those targets builds, and a failed step fails them.

Examples:
  tools/check-compile-all.py                     # everything, two at a time
  tools/check-compile-all.py --only uikit        # targets whose name contains "uikit"
  tools/check-compile-all.py --list              # what would be built
  tools/check-compile-all.py --jobs 4 --json out.json
"""
import argparse
import concurrent.futures
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import tomllib

ROOT = Path(__file__).resolve().parents[1]
HAXEON = ROOT / "haxeon/scripts/haxeon"
REGISTRY = ROOT / "tools/compile-sweep.json"
CODE = re.compile(r"\bE\d{4}\b")


def tracked(*patterns):
    listed = subprocess.run(["git", "ls-files", *patterns], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return [line for line in listed.splitlines() if line]


def load_manifest(path):
    if path.suffix == ".toml":
        return tomllib.loads(path.read_text(encoding="utf-8"))
    return json.loads(path.read_text(encoding="utf-8"))


def is_manifest(path):
    """A Haxeon project manifest, told by its content: other JSON/TOML files share the haxeon.* names."""
    try:
        data = load_manifest(ROOT / path)
    except (OSError, ValueError, tomllib.TOMLDecodeError):
        return False
    return isinstance(data, dict) and "version" in data and ("entry" in data or "package" in data)


def discover_projects():
    """Every project manifest: haxeon.{toml,json}, its variants, and the manifests Materia project files build entrypoints from.

    A Materia project names the manifest its entrypoints compile with (`build.manifest`), often a variant such as
    haxeon.assembly.json whose entry is the entrypoint's module, so building every such manifest compiles every entrypoint.
    """
    found = set(
        path for path in tracked("*haxeon.toml", "*haxeon.*.toml", "*haxeon.json", "*haxeon.*.json") if is_manifest(path)
    )
    for project in tracked("*.project.toml"):
        try:
            build = tomllib.loads((ROOT / project).read_text(encoding="utf-8")).get("build") or {}
        except (OSError, ValueError, tomllib.TOMLDecodeError):
            continue
        manifest = build.get("manifest") if build.get("system") == "haxeon" else None
        if manifest:
            path = os.path.normpath(str(Path(project).parent / manifest))
            if is_manifest(path):
                found.add(path)
    return sorted(found)


def target_name(manifest):
    """The project's directory, with the variant for haxeon.<variant>.{toml,json} (robot-screwdriver:assembly)."""
    directory, file = str(Path(manifest).parent) or ".", Path(manifest).name
    if file in ("haxeon.toml", "haxeon.json"):
        return directory
    for ext in (".toml", ".json"):
        if file.startswith("haxeon.") and file.endswith(ext):
            return f"{directory}:{file[len('haxeon.'):-len(ext)]}"
    return f"{directory}:{file}"


def load_registry():
    if not REGISTRY.exists():
        return {"skip": {}, "setup": [], "commands": []}
    return json.loads(REGISTRY.read_text())


def setup_steps(runnable):
    """The registry's setup steps some runnable target needs, each with the names of the targets it comes before."""
    steps = []
    for step in load_registry().get("setup", []):
        needed = [target["name"] for target in runnable
                  if any(target["name"].startswith(prefix) for prefix in step["before"])]
        if needed:
            steps.append({**step, "targets": needed})
    return steps


def run_setup(step, arguments):
    """Run one setup step; its first error line when it fails, else None."""
    try:
        result = subprocess.run(step["command"], cwd=ROOT, capture_output=True, text=True, timeout=arguments.timeout)
    except subprocess.TimeoutExpired:
        return f"timed out after {arguments.timeout}s"
    return None if result.returncode == 0 else first_error(result.stdout + result.stderr)


def targets(arguments):
    registry = load_registry()
    skipped = registry.get("skip", {})
    found = []
    for manifest in discover_projects():
        name = target_name(manifest)
        if name in skipped:
            found.append({"name": name, "kind": "skipped", "reason": skipped[name]})
            continue
        if "entry" not in load_manifest(ROOT / manifest):
            found.append({"name": name, "kind": "skipped", "reason": "library package, built through the projects that depend on it"})
            continue
        found.append({"name": name, "kind": "project", "manifest": manifest})
    for command in registry.get("commands", []):
        found.append({"name": command["name"], "kind": "command", "command": command["command"],
                      "slow": command.get("slow", False)})
    if arguments.only:
        found = [target for target in found if any(text in target["name"] for text in arguments.only)]
    if arguments.fast:
        found = [target for target in found if not target.get("slow")]
    return found


def first_error(output):
    """The most telling line of a failed build: a diagnostic with a code, an uncaught exception, or the last error."""
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    for line in lines:
        if CODE.search(line) or "Uncaught exception" in line or "IR verification failed" in line:
            return line[:300]
    for line in reversed(lines):
        if "error" in line.lower() or "failed" in line.lower():
            return line[:300]
    return lines[-1][:300] if lines else "no output"


def build(target, arguments):
    started = time.monotonic()
    environment = dict(os.environ)
    if target["kind"] == "project":
        manifest = ROOT / target["manifest"]
        command = [str(HAXEON), "build", "--compiler-only", "--project", str(manifest), "--output",
                   str(Path(arguments.scratch) / (target["name"].replace("/", "_").replace(":", "_") + ".hl"))]
        cwd = manifest.parent
    else:
        command = target["command"]
        cwd = ROOT
    try:
        result = subprocess.run(command, cwd=cwd, env=environment, capture_output=True, text=True, timeout=arguments.timeout)
        output = result.stdout + result.stderr
        ok = result.returncode == 0
    except subprocess.TimeoutExpired:
        ok, output = False, f"timed out after {arguments.timeout}s"
    return {"name": target["name"], "ok": ok, "seconds": round(time.monotonic() - started, 1),
            "error": None if ok else first_error(output), "output": None if ok else output[-4000:]}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--jobs", type=int, default=2, help="targets built at once (each uses a compiler worker of ~1.5 GB)")
    parser.add_argument("--only", action="append", help="build only targets whose name contains this text; repeatable")
    parser.add_argument("--fast", action="store_true", help="skip the registry commands marked slow")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--timeout", type=int, default=1800)
    parser.add_argument("--json", type=Path, help="write the results here")
    parser.add_argument("--scratch", default="/tmp/materia-compile-sweep")
    parser.add_argument("--fail-fast", action="store_true")
    arguments = parser.parse_args()
    os.makedirs(arguments.scratch, exist_ok=True)

    found = targets(arguments)
    runnable = [target for target in found if target["kind"] != "skipped"]
    skipped = [target for target in found if target["kind"] == "skipped"]
    steps = setup_steps(runnable)
    if arguments.list:
        for step in steps:
            print(f"{'setup':8} {step['name']}  (before {len(step['targets'])} targets)")
        for target in found:
            print(f"{target['kind']:8} {target['name']}" + (f"  ({target['reason']})" if target["kind"] == "skipped" else ""))
        return 0
    results = []
    for step in steps:
        error = run_setup(step, arguments)
        print(f"{'ok  ' if error is None else 'FAIL'} setup {step['name']}" + ("" if error is None else f"\n       {error}"),
              flush=True)
        if error is not None:
            blocked = set(step["targets"])
            results += [{"name": name, "ok": False, "seconds": 0, "error": f"setup {step['name']} failed: {error}",
                         "output": None} for name in step["targets"]]
            runnable = [target for target in runnable if target["name"] not in blocked]
    print(f"building {len(runnable)} targets, {len(skipped)} skipped, {arguments.jobs} at a time")
    with concurrent.futures.ThreadPoolExecutor(max_workers=arguments.jobs) as pool:
        futures = {pool.submit(build, target, arguments): target for target in runnable}
        for future in concurrent.futures.as_completed(futures):
            result = future.result()
            results.append(result)
            print(f"{'ok  ' if result['ok'] else 'FAIL'} {result['name']} ({result['seconds']}s)"
                  + ("" if result["ok"] else f"\n       {result['error']}"), flush=True)
            if arguments.fail_fast and not result["ok"]:
                for pending in futures:
                    pending.cancel()
                break
    failed = [result for result in results if not result["ok"]]
    if arguments.json:
        arguments.json.write_text(json.dumps({"results": results, "skipped": skipped}, indent=1) + "\n")
    if skipped:
        print(f"skipped {len(skipped)}: " + ", ".join(target["name"] for target in skipped[:6]) + (", ..." if len(skipped) > 6 else ""))
    print(f"\n{len(results) - len(failed)} of {len(results)} built" + (f"; {len(failed)} failed" if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
