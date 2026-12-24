#!/usr/bin/env bash
# Run the same projection, plus the M3 comparison, on a scratch snapshot of upstream 87cfe9e57.
# usage: run-upstream.sh SNAPSHOT
# SNAPSHOT is a `git archive 87cfe9e57` tree holding a built haxeon/ at that revision's pin (b980faf37).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
snapshot=$(cd "$1" && pwd)
target=$snapshot/app/plans/assembly-audit/aec/prototype/tests
mkdir -p "$target/src"
cp "$here"/tests/src/*.hx "$here"/upstream/*.hx "$target/src/"
sed -i 's/\.hxd")/.hxon")/' "$target"/src/OccurrenceTests.hx
sed 's/^\[dependencies\]$/&\n"projectkit.authoring" = { workspace = true }/' "$here/tests/haxeon.toml" > "$target/haxeon.toml"
export HAXEON_NATIVE_READY=1 HAXEON_COMPILER_SERVER=0
"$snapshot/haxeon/scripts/haxeon" test --project "$target"
