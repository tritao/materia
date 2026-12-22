# CadKit

Headless CAD core with a C ABI and OCCT underneath. NativeKit and Haxeon are
integration layers above `cadkit-core`; they are not core dependencies.

## HXD parts

Open the [mounting plate](examples/mounting-plate.part.hxd) or [pivot lug](examples/lug.part.hxd) with
`cadkit.parametric.DocumentHxd.parse(source)`. Both use the [generated part contract](schemas/parametric.schema.hxd).
The lug uses a `constrained` feature. Points, entities and constraints carry persistent IDs.
Line and arc endpoints refer to point IDs within that sketch. An arc also names a center point
and defaults to counterclockwise travel. This matches the authored model in `SketchEditor`.

Point coordinates and circle radii seed the solver. In the example, `distance "Reach" #41`
moves the straight edge from its initial −56 mm to −60 mm. Changing its `length` to 75 mm
leaves the authored coordinates intact. Nested constraint changes rebuild the projection,
while ordinary feature parameters can still use incremental recomputation.

## Build the first smoke test

```sh
cmake -S . -B build/debug -DCMAKE_BUILD_TYPE=Debug
cmake --build build/debug --parallel
ctest --test-dir build/debug --output-on-failure
```

The first configure builds the pinned vendored OCCT source with the foundation
and modeling modules needed by the initial primitive, bounds, transform, and
tessellation/topology/boolean API. OCCT is currently pinned to stable release
`V8_0_1`.

## Haxeon integration

`cadkit-core` remains headless and depends only on OCCT and the standard
library. Haxeon consumes its annotated C ABI from above; it is not a core
dependency. The default build produces a shared `libcadkit-core` for
Haxeon's dynamic FFI loader. See [`haxe/README.md`](haxe/README.md) for HXI
generation and the runtime smoke test.

## Building OCCT once

Compiling OCCT takes most of an hour, so a build never starts it by accident. CadKit uses a prebuilt install of the
pinned source, found through `CADKIT_OCCT_DIR` or in the shared cache at
`<checkout>/../materia-cache/occt-<revision>-release` (the revision is the last commit that touched
`third_party/occt`; `MATERIA_CACHE_DIR` moves the cache). Create it once with:

```sh
cadkit/scripts/build-occt-prefix.sh
```

Every checkout and worktree next to that cache then finds it automatically. If it is missing, configuring fails with
that instruction. To compile OCCT as part of one build instead, pass `-DCADKIT_BUILD_OCCT_FROM_SOURCE=ON` (or set the
environment variable of the same name). A changed OCCT pin changes the revision, so the old prefix is not reused.

STEP export honors `SOURCE_DATE_EPOCH` (nonnegative Unix seconds, UTC) when set.
This fixes the creation timestamp and numbers generated product/occurrence
identifiers per file for reproducible exports. Normal exports keep the current
creation time and OCCT identifiers. Invalid timestamps are rejected before writing.
