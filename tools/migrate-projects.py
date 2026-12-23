#!/usr/bin/env python3
"""One-time conversion of Materia v1 generator manifests. Never overwrites or deletes files."""
import argparse
import json
from pathlib import Path
import tomllib
import sys


def fields(table, required, optional=()):
    missing = set(required) - table.keys()
    extra = table.keys() - set(required) - set(optional)
    if missing or extra:
        raise ValueError(f"missing {sorted(missing)}, unknown {sorted(extra)}")


def literal(value):
    if not isinstance(value, (str, bool, list)) or (
        isinstance(value, list) and not all(isinstance(item, str) for item in value)
    ):
        raise ValueError(f"unsupported value {value!r}")
    return json.dumps(value, ensure_ascii=False)


def convert(project):
    fields(project, ["name", "format", "version", "build", "entrypoints", "defaultEntrypoint"],
           ["variants", "defaultVariant", "dynamicParts", "robotMotions", "uiExtension"])
    build = project["build"]
    fields(build, ["system", "manifest"])
    if (project["format"], project["version"], build["system"]) != ("materia.project", 1, "haxeon"):
        raise ValueError("expected a v1 Materia Haxeon project")
    lines = [f'project {literal(project["name"])} {{', '  version = 1',
             f'  manifest = {literal(build["manifest"])}']

    def emit(source, keys, indent="    "):
        for key in keys:
            if key in source:
                lines.append(f"{indent}{key} = {literal(source[key])}")

    emit(project, ["defaultEntrypoint", "defaultVariant", "dynamicParts", "robotMotions"], "  ")
    if "uiExtension" in project:
        keys = ["kind", "protocol", "manifest", "command"]
        fields(project["uiExtension"], keys)
        lines.extend(["", "  uiExtension {"])
        emit(project["uiExtension"], keys)
        lines.append("  }")
    for name, entry in project["entrypoints"].items():
        fields(entry, ["kind", "module", "function"], ["cache", "documentInput", "reconcilesSavedRecipe"])
        if entry["kind"] != "cad-preview":
            raise ValueError(f"unsupported entrypoint {name}")
        lines.extend(["", f"  entrypoint {literal(name)} {{"])
        emit(entry, ["module", "function", "documentInput", "reconcilesSavedRecipe"])
        if "cache" in entry:
            fields(entry["cache"], [], ["inputs"])
            lines.append("    cache = true")
            if "inputs" in entry["cache"]:
                print(f"{name}: retiring cache.inputs; generator reads are recorded automatically", file=sys.stderr)
        lines.append("  }")
    for variant in project.get("variants", []):
        fields(variant, ["id", "label", "entrypoint", "summary", "kind"])
        lines.extend(["", f'  variant {literal(variant["id"])} {{'])
        emit(variant, ["label", "entrypoint"])
        if variant["kind"] not in ("demo", "configuration"):
            emit(variant, ["kind"])
        emit(variant, ["summary"])
        lines.append("  }")
    return "\n".join([*lines, "}", ""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    for path in parser.parse_args().paths:
        if not path.name.endswith(".project.toml"):
            parser.error(f"{path} is not a Materia project manifest")
        output = convert(tomllib.loads(path.read_text(encoding="utf-8")))
        with path.with_suffix(".hxd").open("x", encoding="utf-8") as file:
            file.write(output)
