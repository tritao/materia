#!/usr/bin/env python3
"""Generates the API reference data: one JSON file per kit in docs/api/data/.

Walks the editor's package graph (app/haxeon.toml) like the browser build does, groups the
packages by kit (their top directory, or the package name for Haxeon's own packages), and runs
`haxeon doc --from-project app --output-dir` once: one compiler process types what the packages share a
single time and describes each one's public API in Haxeon's own JSON model
(haxeon/docs/design/API_MODEL.md). This script keeps each kit's described API (not what it
declares `internal`) and turns it into compact JSON for the site (docs/site/scripts/sync.mjs
renders it), writing types as Haxeon's own reference does: by their short names.

    docs/api/generate.py                    rewrite docs/api/data/
    docs/api/generate.py --check            fail if docs/api/data/ is stale
    docs/api/generate.py --kit cadkit       rewrite only docs/api/data/cadkit.json
    docs/api/generate.py --kit cadkit --check

Set HAXEON to another haxeon command than this checkout's haxeon/scripts/haxeon, and
MATERIA_API_SOURCE to a clean checkout (git worktree add --detach DIR HEAD) to generate from
committed sources only.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile
import tomllib


def load_manifest(directory):
    toml_path = os.path.join(directory, "haxeon.toml")
    if os.path.isfile(toml_path):
        with open(toml_path, "rb") as handle:
            return tomllib.load(handle)
    with open(os.path.join(directory, "haxeon.json"), encoding="utf-8") as handle:
        return json.load(handle)


def package_name(manifest):
    """A package's name: a top-level `name` is short for `[package]` with a name alone."""
    return manifest["name"] if "name" in manifest else manifest["package"]["name"]


HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DATA = os.path.join(HERE, "data")
HAXEON = os.environ.get("HAXEON", os.path.join(REPO, "haxeon/scripts/haxeon"))
# The kit sources to read; defaults to this checkout. Point it at a clean checkout of a commit to generate
# exactly what CI sees when the working tree holds uncommitted changes.
SOURCE = os.path.abspath(os.environ.get("MATERIA_API_SOURCE", REPO))

# Packages the editor depends on that are not a public API.
EXCLUDED = {"app"}
# Within a kit, a package with an `internal` segment (stockkit.internal) is implementation detail.
INTERNAL_SEGMENT = "internal"


def load_workspace_deps(source_root):
    ws_path = os.path.join(source_root, "materia.workspace.toml")
    if not os.path.isfile(ws_path):
        return {}
    with open(ws_path, "rb") as handle:
        ws = tomllib.load(handle)
    return {
        name: os.path.normpath(os.path.join(source_root, entry["path"]))
        for name, entry in ws.get("dependencies", {}).items()
        if isinstance(entry, dict) and "path" in entry
    }


def packages():
    """Every package the editor depends on, as (directory, manifest)."""
    found = {}
    workspace_deps = load_workspace_deps(SOURCE)

    def visit(directory):
        directory = os.path.normpath(directory)
        if directory in found:
            return
        manifest = load_manifest(directory)
        found[directory] = manifest
        for dep_name, dependency in manifest.get("dependencies", {}).items():
            if isinstance(dependency, dict) and dependency.get("workspace") is True:
                if dep_name in workspace_deps:
                    visit(workspace_deps[dep_name])
            elif isinstance(dependency, dict) and "path" in dependency:
                visit(os.path.join(directory, dependency["path"]))

    visit(os.path.join(SOURCE, "app"))
    return found


DOMAIN_DIRS = {"core", "aec", "robotics", "sim", "manufacturing"}


def kit_of(directory, manifest):
    relative = os.path.relpath(directory, SOURCE).split(os.sep)
    if relative[0] == "haxeon":
        return package_name(manifest)
    if relative[0] in DOMAIN_DIRS and len(relative) > 1:
        return relative[1]
    return relative[0]


def manifest_path(directory, path):
    """A path of the manifest in `directory`: relative to it, or to SOURCE when it starts with `${workspace}`."""
    if path == "${workspace}" or path.startswith("${workspace}/"):
        return os.path.normpath(SOURCE + path[len("${workspace}"):])
    return os.path.join(directory, path)


def has_sources(directory, manifest):
    """Whether a package has Haxe sources (haxeon-nativekit is native code alone)."""
    for root in manifest.get("sourceRoots", ["src"]):
        for _, _, files in os.walk(manifest_path(directory, root)):
            if any(name.endswith(".hx") for name in files):
                return True
    return False


def kits():
    """Each kit's package directories, those with Haxe sources."""
    grouped = {}
    for directory, manifest in packages().items():
        kit = kit_of(directory, manifest)
        if kit not in EXCLUDED and has_sources(directory, manifest):
            grouped.setdefault(kit, []).append(directory)
    return {kit: sorted(directories) for kit, directories in grouped.items()}


def short_name(path):
    return path.rpartition(".")[2]


def render(node, enclosing=()):
    """A type of the model, written as Haxe source writes it, each declaration by its short name."""
    kind = node["kind"]
    if kind in ("named", "builtin"):
        name = short_name(node["path"]) if kind == "named" else node["path"]
        arguments = [render(argument, enclosing) for argument in node["arguments"]]
        return f"{name}<{', '.join(arguments)}>" if arguments else name
    if kind == "parameter":
        return node["name"]
    if kind == "function":
        arguments = [("?" if optional else "") + render(argument, enclosing)
                     for argument, optional in zip(node["arguments"], node["optional"])]
        return f"({', '.join(arguments)}) -> {render(node['result'], enclosing)}"
    if kind == "anonymous":
        inner = enclosing + (node["id"],)
        return "{" + ", ".join(("?" if field["optional"] else "") + f"{field['name']}:{render(field['type'], inner)}"
                               for field in node["fields"]) + "}"
    if kind == "anonymousRef":
        return "{...}"
    if kind in ("nativeAbstract", "nativeScalar"):
        return node["name"]
    raise ValueError(f"unknown type kind {kind}")


def type_parameters(parameters):
    return f"<{', '.join(parameter['name'] for parameter in parameters)}>" if parameters else ""


def arguments_text(arguments):
    written = []
    for argument in arguments:
        if argument["name"] is None:
            written.append(render(argument["type"]))
            continue
        text = f"{'?' if argument['optional'] and argument['defaultValue'] is None else ''}{argument['name']}:{render(argument['type'])}"
        if argument["defaultValue"] is not None:
            text += f" = {argument['defaultValue']}"
        written.append(text)
    return f"({', '.join(written)})"


def documentation(source):
    """A declaration's doc comment: its prose, then its tags as the comment writes them."""
    doc = source["documentation"]
    if doc is None:
        return ""
    lines = [doc["markdown"].strip()]
    for tag in doc["tags"]:
        lines.append(" ".join(part for part in ("@" + tag["name"], tag["parameter"], tag["text"].strip()) if part))
    return "\n".join(line for line in lines if line).strip()


def is_api(declaration):
    """Whether a declaration is part of its package's API: not `internal`, nor hidden from the reference."""
    source = declaration["source"]
    if source["visibility"] == "internal":
        return False
    for metadata in source["metadata"]:
        if metadata["name"] == "noCompletion" or metadata["name"] == "dox" and "hide" in metadata["arguments"]:
            return False
    return True


def member(node):
    kind = node["kind"]
    entry = {"name": node["name"]}
    if kind == "enumConstructor":
        entry["kind"] = "case"
        entry["signature"] = arguments_text(node["arguments"]) if node["arguments"] else ""
    elif kind in ("constructor", "method", "function", "conversion", "operator"):
        entry["kind"] = "method"
        signature = type_parameters(node["typeParameters"]) + arguments_text(node["arguments"])
        entry["signature"] = signature if kind == "constructor" else f"{signature}:{render(node['result'])}"
    elif kind == "property":
        entry["kind"] = "var"
        entry["signature"] = f"({node['get']}, {node['set']}):{render(node['type'])}"
    elif kind in ("field", "enumValue"):
        entry["kind"] = "var"
        entry["signature"] = ":" + render(node["type"])
    else:
        raise ValueError(f"unknown member kind {kind}")
    if node["isStatic"] and kind != "enumConstructor":
        entry["static"] = True
    if kind == "enumValue" or node.get("isFinal"):
        entry["final"] = True
    source = node["source"]
    if source["documentation"] is None and node.get("inherited"):
        source = node["inherited"]
    doc = documentation(source)
    if doc:
        entry["doc"] = doc
    return entry


def declaration(node, file):
    kind = {"extern": "class"}.get(node["kind"], node["kind"])
    entry = {"name": short_name(node["path"]), "kind": kind}
    if node["typeParameters"]:
        entry["params"] = [parameter["name"] for parameter in node["typeParameters"]]
    entry["file"] = file
    for relation, field in (("extends", "supertypes"), ("implements", "interfaces")):
        if node[field]:
            entry[relation] = [render(related) for related in node[field]]
    underlying = node["underlying"]
    if kind == "abstract" and underlying is not None:
        entry["underlying"] = render(underlying)
    if kind == "typedef" and underlying is not None:
        if underlying["kind"] == "anonymous":
            entry["fields"] = [{"name": field["name"], "kind": "var", "signature": ":" + render(field["type"], (underlying["id"],)),
                                **({"optional": True} if field["optional"] else {})} for field in underlying["fields"]]
        else:
            entry["alias"] = render(underlying)
    doc = documentation(node["source"])
    if doc:
        entry["doc"] = doc
    if kind != "typedef":
        members = [member(child) for child in node["members"] if is_api(child)]
        if members:
            entry["fields"] = members
    return entry


def describe(directories):
    """The API model `haxeon doc` writes for each package in `directories`, all from one compiler process."""
    with tempfile.TemporaryDirectory() as scratch:
        output = os.path.join(scratch, "models")
        result = subprocess.run([HAXEON, "doc", "--from-project", os.path.join(SOURCE, "app"), "--output-dir", output,
                                 "--build-dir", os.path.join(scratch, "build"), "-v", "quiet", "--color=never"],
                                cwd=SOURCE, capture_output=True, text=True)
        if result.returncode != 0:
            sys.stderr.write((result.stdout + result.stderr).strip() + "\nhaxeon doc failed\n")
            raise SystemExit(1)
        models = {}
        for directory in directories:
            # `haxeon doc` names each file after its package, a "/" in the name written "-".
            name = package_name(load_manifest(directory)).replace("/", "-")
            with open(os.path.join(output, name + ".json"), encoding="utf-8") as handle:
                models[directory] = json.load(handle)
        return models


def convert(kit, models):
    """A kit's compact reference from the API models of its packages, given as (directory, model) pairs."""
    by_package = {}
    seen = set()

    def add(path, entry):
        package = path.rpartition(".")[0]
        if INTERNAL_SEGMENT in package.split(".") or path in seen:
            return
        seen.add(path)
        by_package.setdefault(package or "(top level)", []).append(entry)

    for directory, model in models:
        described = set(model["described"])

        def source_file(source):
            return os.path.relpath(os.path.join(directory, source["position"]["file"]), SOURCE).replace(os.sep, "/")

        for node in model["types"]:
            if node["module"] in described and is_api(node):
                add(node["path"], declaration(node, source_file(node["source"])))
        for module in model["modules"]:
            members = [member(child) for child in module["members"] if is_api(child)] if module["path"] in described else []
            if members:
                add(module["path"] + "#module", {"name": short_name(module["path"]), "kind": "module",
                                                  "file": os.path.relpath(os.path.join(directory, module["file"]), SOURCE).replace(os.sep, "/"),
                                                  "fields": members})
    return {
        "kit": kit,
        "packages": [
            {"name": name, "types": sorted(types, key=lambda t: (t["name"], t["kind"]))}
            for name, types in sorted(by_package.items())
        ],
    }


def generate(grouped):
    ordered = sorted(grouped.items())
    models = describe(sorted({directory for _, directories in ordered for directory in directories}))
    outputs = {}
    for kit, directories in ordered:
        data = convert(kit, [(directory, models[directory]) for directory in directories])
        if data["packages"]:
            outputs[kit + ".json"] = json.dumps(data, indent=1, ensure_ascii=False, sort_keys=False) + "\n"
    return outputs


def parse_args(argv):
    parser = argparse.ArgumentParser(description="Generate or verify per-kit API reference JSON under docs/api/data/.")
    parser.add_argument("--check", action="store_true", help="fail if selected docs/api/data/*.json files are stale")
    parser.add_argument("--kit", action="append", metavar="NAME[,NAME]",
                        help="limit check or generation to these kit name(s); repeatable or comma-separated")
    return parser.parse_args(argv)


def main(argv=None):
    options = parse_args(sys.argv[1:] if argv is None else argv)
    all_kits = kits()
    selected = [name.strip() for raw in (options.kit or []) for name in raw.split(",") if name.strip()]
    if options.kit is not None and not selected:
        print("--kit requires at least one kit name", file=sys.stderr)
        return 2
    if selected:
        unknown = [name for name in selected if name not in all_kits]
        if unknown:
            print("Unknown kit(s): " + ", ".join(unknown) + "; available: " + ", ".join(sorted(all_kits)),
                  file=sys.stderr)
            return 2
        grouped = {name: all_kits[name] for name in sorted(set(selected))}
    else:
        grouped = all_kits

    outputs = generate(grouped)
    existing = set(os.listdir(DATA)) if os.path.isdir(DATA) else set()
    stale = sorted(name for name, text in outputs.items()
                   if not os.path.exists(os.path.join(DATA, name)) or open(os.path.join(DATA, name), encoding="utf-8").read() != text)
    if not selected:
        stale += sorted(name for name in existing - set(outputs) if name.endswith(".json"))
    if options.check:
        if stale:
            hint = "docs/api/generate.py" + ("" if not selected else " " + " ".join(f"--kit {k}" for k in sorted(grouped)))
            print(f"docs/api/data is stale (run {hint}): " + ", ".join(stale), file=sys.stderr)
            return 1
        scope = f"{len(outputs)} kits" if not selected else f"{len(outputs)} kit(s): {', '.join(sorted(grouped))}"
        print(f"docs/api/data is current ({scope})")
        return 0
    os.makedirs(DATA, exist_ok=True)
    if not selected:
        for name in existing - set(outputs):
            if name.endswith(".json"):
                os.remove(os.path.join(DATA, name))
    for name, text in outputs.items():
        with open(os.path.join(DATA, name), "w", encoding="utf-8") as handle:
            handle.write(text)
    types = sum(len(p["types"]) for text in outputs.values() for p in json.loads(text)["packages"])
    print(f"docs/api/data: {len(outputs)} kits, {types} types")
    return 0


if __name__ == "__main__":
    sys.exit(main())
