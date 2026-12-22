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
"""

import json
import os
import re
import sys
import tomllib


def load_manifest(directory: str) -> dict:
    toml_path = os.path.join(directory, "haxeon.toml")
    if os.path.isfile(toml_path):
        with open(toml_path, "rb") as handle:
            return tomllib.load(handle)
    with open(os.path.join(directory, "haxeon.json"), encoding="utf-8") as handle:
        return json.load(handle)


def own_paths(roots: list[str], files: list[str]) -> list[str]:
    """The dot paths that reach only these roots' modules: each top-level module, and for each top-level directory
    the longest package all its modules share."""
    identifier = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
    entries: set[str] = set()
    groups: dict[str, list[list[str]]] = {}
    for file in files:
        root = max((root for root in roots if file.startswith(root.rstrip("/") + "/")), key=len)
        parts = os.path.relpath(file, root).split(os.sep)
        if len(parts) == 1:
            module = parts[0][:-len(".hx")]
            if identifier.match(module):
                entries.add(module)
        elif all(identifier.match(part) for part in parts[:-1]):
            groups.setdefault(parts[0], []).append(parts[:-1])
    for group in groups.values():
        prefix = os.path.commonprefix(group)
        entries.add(".".join(prefix))
    return sorted(entries)


def main() -> int:
    options = [argument for argument in sys.argv[1:] if argument.startswith("--")]
    positional = [argument for argument in sys.argv[1:] if not argument.startswith("--")]
    omitted = {option[len("--omit="):] for option in options if option.startswith("--omit=")}
    if len(positional) != 1 or len(omitted) != len(options):
        print("usage: guest-arguments.py APP_MANIFEST [--omit=PACKAGE ...]", file=sys.stderr)
        return 2
    manifest_path = os.path.abspath(positional[0])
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
        name = manifest["package"]["name"]
        if name in omitted:
            unused_omissions.discard(name)
            return
        if "haxe" in manifest.get("compat", []):
            compat_haxe = True
        raw_roots = manifest.get("sourceRoots", ["src"])
        unscoped = set(manifest.get("unscopedSourceRoots", []))
        roots = [os.path.join(directory, root) for root in raw_roots]
        arguments.extend("--root=" + root for root in roots)
        # Like the package resolver: every .hx file below the roots, unless the manifest lists sources.
        below = [os.path.join(parent, file) for root in roots for parent, _, files in os.walk(root)
                 for file in files if file.endswith(".hx")]
        listed = manifest.get("sources")
        sources.extend([os.path.join(directory, source) for source in listed] if listed else below)
        root_package = manifest.get("rootPackage")
        scoped = manifest.get("scopeSourceRoots", True)
        if root_package:
            for raw_root, root in zip(raw_roots, roots):
                if raw_root not in unscoped:
                    arguments.append(f"--package-root={root_package}={root}")
        elif scoped:
            for raw_root, root in zip(raw_roots, roots):
                if raw_root not in unscoped:
                    arguments.append(f"--package-root={name}={root}")
        # Like the build's package rules: the package's null-safety mode on its own modules (strict, the
        # compiler's default, needs none) and escaping closure parameters unless it borrows them.
        mode = manifest.get("nullSafety", "strict")
        if mode != "strict":
            paths = [root_package] if root_package else ([name] if scoped else own_paths(roots, below))
            arguments.extend(f"--null-safety={mode}:{path}" for path in paths)
        if manifest.get("closureParameters", "escaping") == "escaping":
            arguments.extend("--escaping-closures=" + root for root in roots)
        ffi = manifest.get("ffi", {})
        skipped: set[str] = set()
        for entry in ffi.get("interfaces", []):
            path = os.path.join(directory, entry if isinstance(entry, str) else entry["path"])
            if isinstance(entry, dict) and "web" not in entry.get("platforms", ["web"]):
                with open(path, encoding="utf-8") as handle:
                    skipped.add(re.search(r"^interface\s+(\w+)", handle.read(), re.MULTILINE).group(1))
                continue
            arguments.append("--ffi-interface=" + path)
        for projection in ffi.get("projections", []):
            path = os.path.join(directory, projection)
            with open(path, encoding="utf-8") as handle:
                if json.load(handle).get("interface") in skipped:
                    continue
            arguments.append("--ffi-projection=" + path)
        if ffi.get("imports"):
            print(f"guest-arguments: {name} uses ffi.imports, which the browser build does not handle yet",
                  file=sys.stderr)
            sys.exit(1)
        for dependency in manifest.get("dependencies", {}).values():
            if "path" not in dependency:
                print(f"guest-arguments: {name} has a non-path dependency", file=sys.stderr)
                sys.exit(1)
            visit(os.path.join(directory, dependency["path"]))

    visit(os.path.dirname(manifest_path))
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
