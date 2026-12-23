#!/usr/bin/env python3
"""Keep the project-source test target on the app's dependency graph."""

import json
import tomllib
from pathlib import Path


app_dir = Path(__file__).resolve().parents[1]
toml_path = app_dir / "tests/project-source/haxeon.toml"
source_path = toml_path if toml_path.is_file() else app_dir / "tests/project-source/haxeon.json"
source = tomllib.loads(source_path.read_text(encoding="utf-8")) if source_path.suffix == ".toml" else json.loads(source_path.read_text(encoding="utf-8"))
app_dependency = source["dependencies"].get("app", {})
if app_dependency.get("workspace"):
    workspace_path = app_dir.parent / "materia.workspace.toml"
    workspace = tomllib.loads(workspace_path.read_text(encoding="utf-8"))
    inherited = workspace_path.parent / workspace["dependencies"]["app"]["path"]
else:
    inherited = source_path.parent / app_dependency.get("path", "")
if inherited.resolve() != app_dir:
    raise SystemExit("Project-source tests must inherit the app package")
print("Project-source dependencies inherit app")
