#!/usr/bin/env bash
# Runs the editor as last built (haxeon build --project app): the app executable, which finds its libraries beside
# itself and Materia's checkout above itself. Relative paths in the arguments are read from the working directory.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
executable="$repo_root/app/build/linux/app/app"

if [[ ! -x "$executable" ]]; then
	echo "Materia has no built app. Run ./haxeon/scripts/haxeon build --project app first." >&2
	exit 1
fi
exec "$executable" "$@"
