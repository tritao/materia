#!/usr/bin/env python3
"""Keep the project-source test target inheriting the app package."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "checks"))
from haxeon_manifest import load_manifest, workspace_packages  # noqa: E402


def check_project_source_dependencies(app_dir: Path) -> None:
    source_dir = app_dir / "tests/project-source"
    app_dependency = load_manifest(source_dir)["dependencies"].get("app", {})
    if app_dependency.get("workspace"):
        inherited = workspace_packages(app_dir.parent / "materia.workspace.toml")["app"]
    else:
        inherited = source_dir / app_dependency.get("path", "")
    if inherited.resolve() != app_dir.resolve():
        raise SystemExit("Project-source tests must inherit the app package")


def check_all(app_dir: Path) -> None:
    check_project_source_dependencies(app_dir)


def main(app_dir: Path | None = None) -> None:
    target = app_dir if app_dir is not None else Path(__file__).resolve().parents[1]
    check_all(target)
    print("Project-source dependencies inherit app")


if __name__ == "__main__":
    main()
