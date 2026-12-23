#!/usr/bin/env bash
# Checks the generated Haxe records against the wire vectors the C++ tests read. Needs no native library.
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
haxeon_root=${HAXEON_ROOT:-"$script_dir/../../../../../haxeon"}
exec "$haxeon_root/scripts/haxeon" run --quiet --project "$script_dir/haxeon.toml" -- \
	"$script_dir/../fixtures/sensor_wire_vectors.tsv"
