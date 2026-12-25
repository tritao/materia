#!/usr/bin/env bash
# run.sh REVISION BUILT_HAXEON_CHECKOUT HOUSE
# Exports the headless packages of REVISION to a temporary workspace and runs the probe there. Nothing in a checkout changes.
set -euo pipefail
revision=$1 haxeon=$2 house=$3
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d /tmp/assembly-boundary-probe.XXXXXX)
trap 'rm -rf "$work"' EXIT
top=$(git -C "$here" rev-parse --show-toplevel)
git -C "$top" archive "$revision" materia.workspace.toml aec core/componentkit core/projectkit core/spatialkit \
	core/materialkit core/drawingkit | tar -x -C "$work"
# Earlier audit revisions predate FramingKit's SupplyKit dependency.
if git -C "$top" cat-file -e "$revision:core/supplykit" 2>/dev/null; then
	git -C "$top" archive "$revision" core/supplykit | tar -x -C "$work"
fi
ln -s "$haxeon" "$work/haxeon"
# The CLI finds tests in a directory of that name.
mkdir "$work/probe"
cp -r "$here" "$work/probe/tests"
cp "$work/$house" "$work/probe/tests/house.txt"
cd "$work"
HAXEON_NATIVE_READY=1 haxeon/scripts/haxeon test --project probe/tests
