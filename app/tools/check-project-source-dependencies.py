#!/usr/bin/env python3
"""Keep the project-source test target inheriting the app package."""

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


def check_all(app_dir: Path) -> None:
    check_project_source_dependencies(app_dir)


def main(app_dir: Path | None = None) -> None:
    target = app_dir if app_dir is not None else Path(__file__).resolve().parents[1]
    check_all(target)
    print("Project-source dependencies inherit app")


if __name__ == "__main__":
    main()
