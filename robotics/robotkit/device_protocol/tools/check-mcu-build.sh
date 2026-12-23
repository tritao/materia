#!/usr/bin/env bash
set -euo pipefail

device_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
target=thumbv7em-none-eabihf

# The package also has POSIX PTY binaries, which are host-only.
cargo build --manifest-path "$device_dir/Cargo.toml" --target "$target" --lib -p robotkit-device-protocol
# --manifest-path does not load the board directory's Cargo configuration.
# Load its linker script explicitly so invoking this check outside that directory
# cannot report success for an empty ELF after section garbage collection.
cargo build --config "$device_dir/boards/nucleo-g474re/.cargo/config.toml" \
    --manifest-path "$device_dir/boards/nucleo-g474re/Cargo.toml" --target "$target"
