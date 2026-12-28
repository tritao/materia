#!/usr/bin/env bash
# Compare the checked-out ComponentKit sources with a separate Haxeon SDK.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
sdk=$(cd "${1:-$root/../haxeon}" && pwd)
bt=$(cd "${2:-$root/../beartooth}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tests/src" "$work/componentkit"
cp -R "$root/core/componentkit/src" "$work/componentkit/"
cp "$root/core/componentkit/tests/src/"*.hx "$root/core/componentkit/tests/compatibility/Fixtures.hx" "$work/tests/src/"
cp "$root/aec/archkit/examples/window-hosts.hxon" "$root/aec/archkit/schemas/building.schema.hxon" \
   "$root/manufacturing/machinekit/tests/authoring/motor-mount.hxon" "$bt/libs/document-procedural/examples/boxes.bt" "$work/tests/"
ln -s "$sdk/packages" "$work/packages"
ln -s "$root/core/spatialkit" "$work/spatialkit"
cat > "$work/componentkit/haxeon.toml" <<'TOML'
version = 1
compat = ["haxe"]
rootPackage = "componentkit"
sourceRoots = ["src"]
publish = false
[package]
name = "componentkit"
[dependencies]
spatialkit = { path = "../spatialkit" }
haxeon-document = { path = "../packages/document" }
haxeon-expression = { path = "../packages/expression" }
haxeon-schema = { path = "../packages/schema" }
TOML
cat > "$work/tests/haxeon.toml" <<'TOML'
version = 1
compat = ["haxe"]
sourceRoots = ["src"]
scopeSourceRoots = false
publish = false
[package]
name = "componentkit-compatibility"
[dependencies]
componentkit = { path = "../componentkit" }
spatialkit = { path = "../spatialkit" }
haxeon-document = { path = "../packages/document" }
haxeon-expression = { path = "../packages/expression" }
haxeon-schema = { path = "../packages/schema" }
TOML
"$sdk/scripts/haxeon" test --project "$work/tests"
