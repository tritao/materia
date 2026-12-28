"""Reads Haxeon manifests as `haxeon` does (haxeon/docs/reference/MANIFEST.md), for the scripts that walk packages.

A manifest leaves out what it inherits from the nearest `*.workspace.toml` above it, and may use short forms: a top-level
`name`, and `dependencies = ["a"]` or `a = "workspace"` for `{ workspace = true }`. `load_manifest` writes these out, and
`workspace_packages` gives the directories of a workspace's packages, declared or found by its `members`.
"""

import functools
import re
import tomllib
from pathlib import Path

MANIFEST = "haxeon.toml"
# Directories the wildcards of `members` never enter, besides hidden ones.
SKIPPED = {"build", "out", "node_modules", "target"}
# The settings of `[defaults]` that a manifest inherits when it leaves them out.
INHERITED = ("nullSafety", "warningsAsErrors", "scopeSourceRoots", "target", "closureParameters")


def expand(data: dict) -> dict:
    """The manifest `data` with its short forms written out."""
    data = dict(data)
    if "name" in data:
        data["package"] = {**data.get("package", {}), "name": data.pop("name")}
    dependencies = data.get("dependencies", {})
    if isinstance(dependencies, list):
        dependencies = {name: "workspace" for name in dependencies}
    data["dependencies"] = {name: {"workspace": True} if source == "workspace" else source
                            for name, source in dependencies.items()}
    return data


def is_project(data: object) -> bool:
    """Whether a parsed TOML or JSON file is a project manifest: it has an entry, or names its package."""
    return isinstance(data, dict) and ("entry" in data or "package" in data or isinstance(data.get("name"), str))


@functools.cache
def _workspace_file(directory: Path) -> Path | None:
    for parent in (directory, *directory.parents):
        if found := sorted(parent.glob("*.workspace.toml")):
            return found[0]
    return None


@functools.cache
def _read(path: Path) -> dict:
    return tomllib.loads(path.read_text(encoding="utf-8"))


def load_manifest(directory: str | Path) -> dict:
    """The `haxeon.toml` in `directory`, with its short forms, its package's name and its inherited defaults written out."""
    directory = Path(directory).resolve()
    data = expand(_read(directory / MANIFEST))
    data["package"] = {"name": directory.name, **data.get("package", {})}
    workspace = _workspace_file(directory)
    defaults = _read(workspace).get("defaults", {}) if workspace else {}
    for key in INHERITED:
        if key in defaults:
            data.setdefault(key, defaults[key])
    return data


def _pattern(glob: str) -> re.Pattern:
    """Matches the directories `glob` names; `**` stands for any number of them, none too."""
    parts = []
    for segment in glob.strip("/").split("/"):
        parts.append(r"(?:[^/]+/)*" if segment == "**" else re.escape(segment).replace(r"\*", "[^/]*") + "/")
    return re.compile("".join(parts))


def _members(root: Path, members: list[str], exclude: list[str]) -> list[Path]:
    """The directories below `root` that hold a haxeon.toml, match one of `members` and lie in none of `exclude`."""
    included, excluded = [_pattern(glob) for glob in members], [_pattern(glob) for glob in exclude]
    found = []

    def walk(directory: Path, relative: str) -> None:
        if relative and any(pattern.fullmatch(relative) for pattern in excluded):
            return
        if (directory / MANIFEST).is_file() and any(pattern.fullmatch(relative) for pattern in included):
            found.append(directory)
        for child in sorted(directory.iterdir()):
            if child.is_dir() and not child.is_symlink() and not child.name.startswith(".") and child.name not in SKIPPED:
                walk(child, f"{relative}{child.name}/")

    # Only below the directories the patterns name, not all of the workspace.
    tops = sorted({glob.split("/")[0] for glob in members})
    if any("*" in top for top in tops):
        walk(root, "")
    else:
        for top in tops:
            if (root / top).is_dir():
                walk(root / top, f"{top}/")
    return found


def workspace_packages(workspace_file: str | Path) -> dict[str, Path]:
    """The directory of each package the workspace's manifests may depend on, by name: those of its `[dependencies]`, which go
    first, and the libraries its `members` find."""
    path = Path(workspace_file).resolve()
    data = _read(path)
    packages = {name: (path.parent / source["path"]).resolve()
                for name, source in data.get("dependencies", {}).items() if isinstance(source, dict) and "path" in source}
    declared = set(packages)
    for directory in _members(path.parent, data.get("members", []), data.get("exclude", [])):
        manifest = expand(_read(directory / MANIFEST))
        names_itself = "name" in manifest.get("package", {})
        in_tests = "test" in manifest or "tests" in directory.relative_to(path.parent).parts
        name = manifest.get("package", {}).get("name", directory.name)
        if "entry" in manifest or (in_tests and not names_itself) or name in declared:
            continue
        if name in packages:
            raise ValueError(f'{path} has two members named "{name}": {packages[name]} and {directory}')
        packages[name] = directory
    return packages
