#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../../../../.." && pwd)
mkdir -p "$root/build/rf4-web-client"
cd "$root/haxeon"
.tools/haxe/haxe common.hxml --run compiler.driver.CompilerMain \
  --target=wasm32 --entry=MoonrakerWebCompile --output=../build/rf4-web-client/client.wasm \
  --root=../robotics/processkit/tests/moonraker/web --root=../robotics/processkit/haxe --root=packages/platform/src \
  --ffi-interface=packages/platform/bindings/nativekit.hxi \
  --ffi-projection=packages/platform/bindings/nativekit.hxmap \
  --ffi-interface=packages/platform/bindings/nativekit-net.hxi \
  --ffi-projection=packages/platform/bindings/nativekit-net.hxmap \
  ../robotics/processkit/tests/moonraker/web/MoonrakerWebCompile.hx
