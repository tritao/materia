#!/usr/bin/env python3
"""Keep the project-source test target and live-dev manifest aligned with app/haxeon.toml."""

import json
import tomllib
from pathlib import Path


def _load_manifest(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".toml":
        return tomllib.loads(text)
    return json.loads(text)


def check_project_source_dependencies(app_dir: Path) -> None:
    toml_path = app_dir / "tests/project-source/haxeon.toml"
    source_path = toml_path if toml_path.is_file() else app_dir / "tests/project-source/haxeon.json"
    source = _load_manifest(source_path)
    app_dependency = source.get("dependencies", {}).get("app", {})
    if app_dependency.get("workspace"):
        workspace_path = app_dir.parent / "materia.workspace.toml"
        workspace = tomllib.loads(workspace_path.read_text(encoding="utf-8"))
        inherited = workspace_path.parent / workspace["dependencies"]["app"]["path"]
    else:
        inherited = source_path.parent / app_dependency.get("path", "")
    if inherited.resolve() != app_dir.resolve():
        raise SystemExit("Project-source tests must inherit the app package")


def check_live_manifest_dependencies(app_dir: Path) -> None:
    app_manifest = _load_manifest(app_dir / "haxeon.toml")
    live_manifest = _load_manifest(app_dir / "haxeon.live.toml")

    app_deps = app_manifest.get("dependencies", {})
    live_deps = live_manifest.get("dependencies", {})
    problems = []

    missing_deps = sorted(name for name in app_deps if name not in live_deps)
    if missing_deps:
        problems.append(
            "missing dependencies in app/haxeon.live.toml: " + ", ".join(missing_deps)
        )

    mismatched_deps = sorted(
        name for name in app_deps if name in live_deps and live_deps[name] != app_deps[name]
    )
    if mismatched_deps:
        problems.append(
            "mismatched dependencies in app/haxeon.live.toml: " + ", ".join(mismatched_deps)
        )

    app_cmake = app_manifest.get("native", {}).get("cmake", {})
    live_cmake = live_manifest.get("native", {}).get("cmake", {})

    app_inputs = app_cmake.get("inputs", [])
    live_inputs = set(live_cmake.get("inputs", []))
    missing_inputs = [item for item in app_inputs if item not in live_inputs]
    if missing_inputs:
        problems.append(
            "missing native.cmake.inputs in app/haxeon.live.toml: " + ", ".join(missing_inputs)
        )

    app_libraries = app_cmake.get("libraries", [])
    live_libraries = set(live_cmake.get("libraries", []))
    missing_libraries = [item for item in app_libraries if item not in live_libraries]
    if missing_libraries:
        problems.append(
            "missing native.cmake.libraries in app/haxeon.live.toml: " + ", ".join(missing_libraries)
        )

    if problems:
        raise SystemExit(
            "app/haxeon.live.toml drifted from app/haxeon.toml: " + "; ".join(problems)
        )


def check_all(app_dir: Path) -> None:
    check_project_source_dependencies(app_dir)
    check_live_manifest_dependencies(app_dir)


def main(app_dir: Path | None = None) -> None:
    target = app_dir if app_dir is not None else Path(__file__).resolve().parents[1]
    check_all(target)
    print("Project-source dependencies inherit app; app/haxeon.live.toml includes all app/haxeon.toml dependencies")


if __name__ == "__main__":
    main()
