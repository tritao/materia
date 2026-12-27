#!/usr/bin/env python3
"""Verify that production packages under core/ have zero dependencies on upper domain layers."""

from __future__ import annotations

import pathlib
import sys
import tomllib

UPPER_ROOTS = ("aec", "manufacturing", "robotics", "sim", "machines")
EXCLUDED_PARTS = {"tests", "examples", "benchmarks", "build"}


def is_production_manifest(path: pathlib.Path, repo_root: pathlib.Path) -> bool:
    rel = path.relative_to(repo_root)
    return not any(part in EXCLUDED_PARTS for part in rel.parts)


def collect_upper_packages(repo_root: pathlib.Path) -> dict[str, str]:
    upper: dict[str, str] = {}
    for root in UPPER_ROOTS:
        root_dir = repo_root / root
        if not root_dir.is_dir():
            continue
        for manifest in sorted(root_dir.rglob("haxeon.toml")):
            if not is_production_manifest(manifest, repo_root):
                continue
            data = tomllib.loads(manifest.read_text(encoding="utf-8"))
            name = data.get("package", {}).get("name")
            if isinstance(name, str) and name:
                upper[name] = str(manifest.relative_to(repo_root))
    return upper


def main() -> int:
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    upper = collect_upper_packages(repo_root)
    core_dir = repo_root / "core"
    core_manifests = [
        m for m in sorted(core_dir.rglob("haxeon.toml")) if is_production_manifest(m, repo_root)
    ]
    app_core = repo_root / "app" / "core" / "haxeon.toml"
    if app_core.is_file():
        core_manifests.append(app_core)

    violations: list[str] = []
    for manifest in core_manifests:
        data = tomllib.loads(manifest.read_text(encoding="utf-8"))
        deps = data.get("dependencies", {})
        if not isinstance(deps, dict):
            continue
        for dep in sorted(deps.keys()):
            if dep in upper:
                rel = manifest.relative_to(repo_root)
                violations.append(f"  {rel} -> {dep} ({upper[dep]})")

    if violations:
        print("Core boundary check FAILED: core/ and app/core packages must not depend on upper domain layers:", file=sys.stderr)
        for line in violations:
            print(line, file=sys.stderr)
        return 1

    print(
        f"Core boundaries passed: {len(core_manifests)} core + app-core packages have 0 dependencies on "
        f"{len(upper)} upper-layer packages ({', '.join(UPPER_ROOTS)})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
