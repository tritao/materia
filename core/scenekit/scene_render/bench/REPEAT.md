# Repeated scene benchmark

Build a separate desktop editor with the SceneKit CMake option
`-DNKSCENE_REPEAT_BENCHMARK=ON`. The default editor omits the benchmark.
The optional code runs synchronously on the rendering thread. Use a fresh
directory and a dedicated process. From the Materia root, with the benchmark
build installed in the app build directory, run the following commands.

```sh
export NKSCENE_REPEAT_DIR=$(mktemp -d)
bench=scenekit/scene_render/bench
NKGPU_TRACE_BUFFERS=1 app/run-built.sh --frames=8 \
  --capture-dir="$NKSCENE_REPEAT_DIR/desktop" \
  --project="$PWD/framingkit/examples/housing-t2-m3.hxd" &
pid=$!
# Optional on Linux with Intel i915
python3 "$bench/sample_i915.py" "$pid" "$NKSCENE_REPEAT_DIR" &
wait "$pid"
python3 "$bench/summarize_repeat.py" "$NKSCENE_REPEAT_DIR" > "$NKSCENE_REPEAT_DIR/summary.csv"
```

The first viewport plan with at least 100 visible items supplies the meshes.
The test skips hidden and empty parts and includes off-camera geometry. Each
placement gets an independent scene node and world transform, sharing the
original mesh and material resources. The source document stays untouched.
The three sites contain 1, 5 × 2 and 10 × 10 copies with 25% spacing. Framing
uses an orthographic camera with the complete site visible at 960 × 720, one
sample per pixel. The test stops if the expected number of parts is missing.

Each case writes a PPM image and 13 records in `frames.csv`. The first draw
includes GPU resource setup. The remaining records alternate six redraws with
six edits. The edit moves one part by 1% of the site pitch and restores it on
the following edit. Each committed edit must patch one instance without a full
plan rebuild. This measures a SceneKit transform edit. It excludes architectural
regeneration, CAD meshing and file loading.

The summary reports medians. Setup includes node creation, commit and plan
compilation. Render time includes submission and synchronous RGBA readback.
The benchmark build allows 30 seconds for readback when the directory variable
is set. Interactive builds retain their two-second limit. Edit-to-pixels is the
median of paired edit and capture durations. Source triangles count mesh input
before any display simplification. Draws include the auxiliary passes.

NativeKit buffer counts and logical bytes are deltas relative to the renderer
before each case. Its image byte counter omits GPU-only render targets. On
Intel Linux, the optional sampler records driver-resident system memory for
the whole process, including the host, graphics allocations and driver caches.
Each sample is labeled with the last completed frame. The summary skips samples
before the first draw and after the last draw of each case. Driver residency
and logical buffer bytes overlap and should never be summed.

## Paired display-detail comparison

For a controlled comparison, set `NKSCENE_REPEAT_REFERENCE_DIR` to a second,
empty directory before launching the benchmark. Use a different directory
for `NKSCENE_REPEAT_DIR`. For each site size the same process runs the reference
first with subpixel filtering disabled, then the filtered case. Both runs
use the same source snapshot, mesh ordering, surface simplification settings
and camera. Summarize each directory separately with `summarize_repeat.py`.
Compare the PPM images as well as frame times. Timings include pixel readback
and can vary with GPU load and warm-up. Omit the optional driver sampler in
paired mode because the two runs share a process and have separate frame logs.

To isolate CAD surface simplification, also set
`NKSCENE_REPEAT_REFERENCE=cad`. This keeps subpixel filtering enabled in
both captures and skips stroked mesh simplification in the reference.
The `cad_triangles_saved` column counts triangles avoided by simplified
CAD indices in the opaque image pass, including instances. It excludes
culled components and separate passes such as picking. Compare cold frame
times as well as redraws because simplification runs on geometry revision.

## GPU pass timings and camera motion

Set `NKSCENE_REPEAT_PASSES=1` for one JSONL trace per site size, sampled
every frame without rewriting the scene inventory. Start with empty output
directories. Set `NKSCENE_REPEAT_REFERENCE=vertices` and the reference
directory to compare the same CAD settings with surface vertex sharing
disabled in the reference. Run the following in each case.

```sh
python3 scenekit/scene_render/bench/summarize_passes.py "$NKSCENE_REPEAT_DIR"
```

The one-house trace adds 12 orbit frames, 12 zoom frames, and six pairs
of studio lighting frames with ambient occlusion off and on. These use
the retained scene and executor. The last capture of each phase is saved
as a PPM. The camera test exercises the renderer independently of UI input.
Motion elapsed time includes plan refresh. The original 13 frames retain
their existing timing boundaries and keep scene edit time separate.

The visibility pass writes depth, face and part information. The surface
pass includes ambient occlusion when enabled. Compare studio and AO surface
timings to estimate its incremental cost. GPU columns are blank if any
sample lacks the corresponding timestamp. Readback measures CPU elapsed
time including waiting on the GPU, so it overlaps the GPU passes.
