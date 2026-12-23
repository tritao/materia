#!/usr/bin/env bash
# Runs the editor as last built (haxeon build --project app): the app executable, which finds its libraries beside
# itself and Materia's checkout above itself. Relative paths in the arguments are read from the working directory.
#
# Optional process allocator (Linux host / headless runs):
#   MATERIA_ALLOCATOR=mimalloc ./app/run-built.sh [...]   # preload libmimalloc.so.2 / libmimalloc.so if installed
#   MATERIA_ALLOCATOR=system   ./app/run-built.sh [...]   # default glibc allocator (same as unset)
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
executable="$repo_root/app/build/linux/app/app"

if [[ ! -x "$executable" ]]; then
	echo "Materia has no built app. Run ./haxeon/scripts/haxeon build --project app first." >&2
	exit 1
fi

find_mimalloc() {
	local arch abi candidate name
	arch=$(uname -m)
	case "$arch" in
		x86_64) abi="x86-64" ;;
		aarch64) abi="AArch64" ;;
		*) abi="" ;;
	esac
	if command -v ldconfig >/dev/null 2>&1; then
		for name in libmimalloc.so.2 libmimalloc.so; do
			candidate=$(ldconfig -p 2>/dev/null | awk -v n="$name" -v abi="$abi" '
				$1 == n && (abi == "" || index($0, abi) > 0) {
					sub(/^.*=> /, "")
					print
					exit
				}
			' || true)
			if [[ -n "$candidate" && -r "$candidate" ]]; then
				printf '%s\n' "$candidate"
				return 0
			fi
		done
	fi
	for name in libmimalloc.so.2 libmimalloc.so; do
		for candidate in \
			"/lib/${arch}-linux-gnu/$name" \
			"/usr/lib/${arch}-linux-gnu/$name" \
			"/usr/local/lib/$name" \
			"/usr/lib64/$name" \
			"/usr/lib/$name"; do
			if [[ -r "$candidate" ]]; then
				printf '%s\n' "$candidate"
				return 0
			fi
		done
	done
	return 1
}

allocator="${MATERIA_ALLOCATOR:-system}"
case "$allocator" in
	""|system|glibc) ;;
	mimalloc)
		if mimalloc_lib=$(find_mimalloc); then
			case ":${LD_PRELOAD:-}:" in
				*"libmimalloc"*) ;;
				*) export LD_PRELOAD="${mimalloc_lib}${LD_PRELOAD:+:$LD_PRELOAD}" ;;
			esac
		else
			echo "warning: MATERIA_ALLOCATOR=mimalloc requested, but libmimalloc.so.2 / libmimalloc.so was not found; falling back to system allocator." >&2
		fi
		;;
	*)
		echo "error: unknown MATERIA_ALLOCATOR='$allocator' (expected: system, glibc, or mimalloc)" >&2
		exit 2
		;;
esac

exec "$executable" "$@"
