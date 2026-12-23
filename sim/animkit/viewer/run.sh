#!/usr/bin/env bash
# Plays an animated glTF's clips: sim/animkit/viewer/run.sh FILE.glb [--clip=NAME]
set -euo pipefail

viewer_root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$viewer_root/../../.." && pwd)
artifact="$viewer_root/build/host/main.hl"

if [[ ! -f "$artifact" ]]; then
	echo "The viewer is not built. Run ./haxeon/scripts/haxeon build --project sim/animkit/viewer/haxeon.toml first." >&2
	exit 1
fi

cd "$repo_root"
exec "$repo_root/haxeon/scripts/haxeon" run --project sim/animkit/viewer/haxeon.toml -- "$@"
