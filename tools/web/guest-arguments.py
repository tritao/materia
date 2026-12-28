#!/usr/bin/env python3
"""Prints the Haxeon compiler arguments for the editor's browser guest, one per line.

The desktop build gets these from `haxeon build`, which resolves app/haxeon.toml's
package graph. Native providers cannot target wasm32 yet, so the browser build walks
the same manifests here: every package's source roots and sources, the package roots
of scoped packages, and its FFI interfaces and projections. Interfaces are portable, so the guest
loads the same files as desktop; an entry whose `platforms` leaves out "web" is skipped, with the
projection maps of its interface.

--omit=PACKAGE leaves a package out of the guest: its sources, its interfaces and its own
dependencies (unless something else reaches them). It is for native packages the browser build
cannot provide yet; the application must keep their uses behind `#if !wasm`.

--generated=DIR is where the modules of the packages' `[[generate]]` entries are written, by a `haxeon check`
of each package that has some.
"""

import glob
import json
import os
import re
import subprocess
import sys
import tomllib


def load_manifest(directory: str) -> dict:
    toml_path = os.path.join(directory, "haxeon.toml")
    if os.path.isfile(toml_path):
        with open(toml_path, "rb") as handle:
            return tomllib.load(handle)
    with open(os.path.join(directory, "haxeon.json"), encoding="utf-8") as handle:
        return json.load(handle)


def find_workspace_root(start_dir: str) -> str | None:
    """The nearest directory at or above `start_dir` that holds materia.workspace.toml."""
    current = os.path.abspath(start_dir)
    while not os.path.isfile(os.path.join(current, "materia.workspace.toml")):
        parent = os.path.dirname(current)
        if parent == current:
            return None
        current = parent
    return current


def package_name(manifest: dict) -> str:
    """A package's name: a top-level `name` is short for `[package]` with a name alone."""
    return manifest["name"] if "name" in manifest else manifest["package"]["name"]


def workspace_defaults(directory: str) -> dict:
    """The `[defaults]` a manifest in `directory` inherits: those of the nearest `*.workspace.toml` at or above it."""
    current = os.path.abspath(directory)
    while not (found := sorted(glob.glob(os.path.join(glob.escape(current), "*.workspace.toml")))):
        parent = os.path.dirname(current)
        if parent == current:
            return {}
        current = parent
    with open(found[0], "rb") as handle:
        return tomllib.load(handle).get("defaults", {})


def manifest_path(directory: str, path: str) -> str:
    """A path of the manifest in `directory`: relative to it, or to the workspace when it starts with `${workspace}`."""
    if path != "${workspace}" and not path.startswith("${workspace}/"):
        return os.path.join(directory, path)
    root = find_workspace_root(directory)
    if root is None:
        sys.exit(f"guest-arguments: {directory} uses {path}, but no materia.workspace.toml encloses it")
    return os.path.normpath(root + path[len("${workspace}"):])


def own_paths(files: list[str]) -> list[str]:
    """The dot paths that reach only these files' modules, as `haxeon build` finds them: each file that declares no
    package as a module, and for each top-level package the longest package all its files share. The declarations
    decide, not the package's name, which may be no dot path."""
    identifier = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
    entries: set[str] = set()
    groups: dict[str, list[list[str]]] = {}
    for file in files:
        with open(file, encoding="utf-8") as handle:
            declared = re.search(r"^\s*package\s+([\w.]+)\s*;", handle.read(), re.MULTILINE)
        if declared is None:
            module = os.path.basename(file)[:-len(".hx")]
            if identifier.match(module):
                entries.add(module)
        else:
            parts = declared.group(1).split(".")
            groups.setdefault(parts[0], []).append(parts)
    for group in groups.values():
        entries.add(".".join(os.path.commonprefix(group)))
    return sorted(entries)


def generate(directory: str, package: str, entries: list[dict], output: str) -> list[tuple[str, str]]:
    """Makes the modules of the `[[generate]]` entries of the package in `directory`, as a check of it does in its
    build directory; each one's source root and module."""
    haxeon = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "haxeon", "scripts", "haxeon")
    build = os.path.join(output, package)
    subprocess.run([haxeon, "check", "-v", "quiet", "--project", directory, "--build-dir", build],
                   check=True, stdout=sys.stderr)
    made = []
    for entry in entries:
        # The directory's name ends in a digest that tells packages of one name apart; here there is one package.
        module = os.path.join(*entry["package"].split("."), entry["name"] + ".hx")
        found = glob.glob(os.path.join(glob.escape(build), "generators", "*", entry["name"], "src", module))
        if len(found) != 1:
            sys.exit(f"guest-arguments: checking {package} made {len(found)} modules for {entry['name']}, not 1")
        made.append((found[0][:-len(module) - 1], found[0]))
    return made


def load_workspace_deps(start_dir: str) -> dict[str, str]:
    root = find_workspace_root(start_dir)
    if root is None:
        return {}
    with open(os.path.join(root, "materia.workspace.toml"), "rb") as handle:
        ws = tomllib.load(handle)
    return {
        name: os.path.normpath(os.path.join(root, entry["path"]))
        for name, entry in ws.get("dependencies", {}).items()
        if isinstance(entry, dict) and "path" in entry
    }


def main() -> int:
    options = [argument for argument in sys.argv[1:] if argument.startswith("--")]
    positional = [argument for argument in sys.argv[1:] if not argument.startswith("--")]
    omitted = {option[len("--omit="):] for option in options if option.startswith("--omit=")}
    generated = [option[len("--generated="):] for option in options if option.startswith("--generated=")]
    if len(positional) != 1 or len(generated) != 1 or len(omitted) + 1 != len(options):
        print("usage: guest-arguments.py APP_MANIFEST --generated=DIR [--omit=PACKAGE ...]", file=sys.stderr)
        return 2
    app_directory = os.path.dirname(os.path.abspath(positional[0]))
    workspace_deps = load_workspace_deps(app_directory)
    unused_omissions = set(omitted)
    arguments: list[str] = []
    sources: list[str] = []
    visited: set[str] = set()
    compat_haxe = False

    def visit(directory: str) -> None:
        nonlocal compat_haxe
        directory = os.path.realpath(directory)
        if directory in visited:
            return
        visited.add(directory)
        manifest = load_manifest(directory)
        inherited = workspace_defaults(directory)
        name = package_name(manifest)
        if name in omitted:
            unused_omissions.discard(name)
            return
        if "haxe" in manifest.get("compat", []):
            compat_haxe = True
        roots = [manifest_path(directory, root) for root in manifest.get("sourceRoots", ["src"])]
        unscoped = {manifest_path(directory, root) for root in manifest.get("unscopedSourceRoots", [])}
        arguments.extend("--root=" + root for root in roots)
        # Like the package resolver: every .hx file below the roots, unless the manifest lists sources.
        below = [os.path.join(parent, file) for root in roots for parent, _, files in os.walk(root)
                 for file in files if file.endswith(".hx")]
        listed = manifest.get("sources")
        sources.extend([manifest_path(directory, source) for source in listed] if listed else below)
        root_package = manifest.get("rootPackage")
        scoped = manifest.get("scopeSourceRoots", True)
        if root_package:
            for root in roots:
                if root not in unscoped:
                    arguments.append(f"--package-root={root_package}={root}")
        elif scoped:
            for root in roots:
                if root not in unscoped:
                    arguments.append(f"--package-root={name}={root}")
        # Like the build's package rules: the package's null-safety mode on its own modules (strict, the
        # compiler's default, needs none) and escaping closure parameters unless it borrows them.
        mode = manifest.get("nullSafety", inherited.get("nullSafety", "strict"))
        if mode != "strict":
            arguments.extend(f"--null-safety={mode}:{path}" for path in own_paths(below))
        if manifest.get("closureParameters", inherited.get("closureParameters", "escaping")) == "escaping":
            arguments.extend("--escaping-closures=" + root for root in roots)
        entries = manifest.get("generate", [])
        if entries:
            for root, module in generate(directory, name, entries, os.path.abspath(generated[0])):
                arguments.extend(["--root=" + root, "--dependency-root=" + root])
                sources.append(module)
        ffi = manifest.get("ffi", {})
        skipped: set[str] = set()
        for entry in ffi.get("interfaces", []):
            path = manifest_path(directory, entry if isinstance(entry, str) else entry["path"])
            if isinstance(entry, dict) and "web" not in entry.get("platforms", ["web"]):
                with open(path, encoding="utf-8") as handle:
                    skipped.add(re.search(r"^interface\s+(\w+)", handle.read(), re.MULTILINE).group(1))
                continue
            arguments.append("--ffi-interface=" + path)
        for projection in ffi.get("projections", []):
            path = manifest_path(directory, projection)
            with open(path, encoding="utf-8") as handle:
                if json.load(handle).get("interface") in skipped:
                    continue
            arguments.append("--ffi-projection=" + path)
        if ffi.get("imports"):
            print(f"guest-arguments: {name} uses ffi.imports, which the browser build does not handle yet",
                  file=sys.stderr)
            sys.exit(1)
        for dep_name, dependency in manifest.get("dependencies", {}).items():
            if isinstance(dependency, dict) and dependency.get("workspace") is True:
                if dep_name not in workspace_deps:
                    print(f"guest-arguments: {name} uses unknown workspace dependency {dep_name}", file=sys.stderr)
                    sys.exit(1)
                visit(workspace_deps[dep_name])
            elif isinstance(dependency, dict) and "path" in dependency:
                visit(os.path.join(directory, dependency["path"]))
            else:
                print(f"guest-arguments: {name} has a non-path dependency", file=sys.stderr)
                sys.exit(1)

    visit(app_directory)
    if unused_omissions:
        print(f"guest-arguments: --omit names packages outside the graph: {', '.join(sorted(unused_omissions))}",
              file=sys.stderr)
        return 1
    if compat_haxe:
        arguments.append("--compat=haxe")
    print("\n".join(arguments + sorted(set(sources))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
