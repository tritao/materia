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

## CAD edges

Use `NKSCENE_REPEAT_REFERENCE=edges` with `NKSCENE_REPEAT_REFERENCE_DIR`
and `NKSCENE_REPEAT_PASSES=1` to compare expanded stroke vertices and
full visibility evaluation against indexed edges and early rejection.
Both cases share surface detail settings, camera motion and instance
page allocation. Section contours continue to use expanded geometry.

Compare the `edges_ms` column, buffer MiB and the seven PPM pairs.
To measure a change to the instance allocator, compare `upload_bytes`
in the same zoom sequence across builds. Orbit and zoom can change the
visible instance list even when the mesh data is unchanged.

## Stroke occlusion

Use `NKSCENE_REPEAT_REFERENCE=occlusion` with `NKSCENE_REPEAT_REFERENCE_DIR`
and `NKSCENE_REPEAT_PASSES=1`. Both runs apply the same display detail filter.
Only the optimized run trims covered stroke instances before submission.
Compare the PPM pairs and the surfaceEdges triangle and draw counts. Include
CPU preparation time when assessing the cost of the coverage tests.

The test uses large triangles from simple opaque meshes. A single triangle must
cover the instance bounds and the visibility sampling margin at a strictly nearer
depth. Only face-identified strokes qualify. A hidden run in the middle of a
batch stays in the draw to avoid splitting it. Clipped and full-detail views
bypass this optimization.

## Indexed visibility

Set `NKSCENE_REPEAT_REFERENCE=visibility` with the reference directory
and pass timings enabled. Both cases render the same triangles in the
same order. The reference submits expanded vertices. The optimized pass
can reuse vertices with identical position and CAD face ID. Explicit
triangle picking and section stencil passes stay expanded in both cases.

Compare `visibility_ms` across camera and edit frames as well as redraws.
The extra index data is retained per geometry revision, so also compare
buffer MiB and cold upload bytes. Check all seven PPM pairs for differences.

## Single-part edit latency

Set `NKSCENE_REPEAT_REFERENCE=lighting` with the reference directory
and `NKSCENE_REPEAT_PASSES=1`. The reference enumerates the full
snapshot to find lights. The optimized path visits only nodes that
reference lights. Both use the same snapshot publication code.

Compare `edit_to_pixels_ms` in the repeat summary with `lighting_cpu_ms`
on edit frames in the pass summary. The latter is part of CPU submission.
It can overlap GPU timestamp intervals when the GPU waits for more commands.
It is blank for older traces. The repeat scene copies geometry and materials
and uses the default light. Explicit lights are covered by scene and GPU tests.

Pass profiling saves the first moved frame and the first restored frame
for each site as `N-edited.ppm` and `N-restored.ppm`. Check those against
the corresponding reference and compare the restored view with `N.ppm`.

For a second pair, use fresh directories and set
`NKSCENE_REPEAT_REFERENCE_LAST=1` to run the optimized case first at
each site size. The output directories keep their original roles.
A speed difference that reverses with run order can reflect warm-up
or contention. Report both runs and compare CPU lighting time separately.

## GPU stroke visibility experiment

The repeat build can generate an 8×8 pixel tile mask on the GPU after the
visible-surface pass. The mask stores one bit for each part ID modulo 32.
A background sample sets every bit, preserving possible silhouettes. The
vertex shader checks up to four tiles around a short projected segment.
A missing bit proves that none of its face samples can show the part.
Collisions keep extra strokes. Long edges and strokes using depth visibility
continue through the ordinary shader. No mask data returns to the CPU.

This experiment needs desktop OpenGL 4.3 with compute, storage buffers and GPU
timers. The renderer still submits the original draws and processes their
vertices. The test measures whether reducing rasterization and fragment work
pays for the extra compute and vertex work. The standard build omits the
experiment.

From the Materia root with a repeat build installed, run the following.

```sh
export NKSCENE_REPEAT_DIR=$(mktemp -d)
export NKSCENE_REPEAT_REFERENCE_DIR=$(mktemp -d)
export NKSCENE_REPEAT_REFERENCE=tiles NKSCENE_REPEAT_PASSES=1
app/run-built.sh --frames=8 --capture-dir="$NKSCENE_REPEAT_DIR/desktop" \
  --project="$PWD/framingkit/examples/housing-t2-m3.hxd"
python3 scenekit/scene_render/bench/compare_tiles.py \
  "$NKSCENE_REPEAT_REFERENCE_DIR" "$NKSCENE_REPEAT_DIR"
```

Repeat with fresh directories and `NKSCENE_REPEAT_REFERENCE_LAST=1` to reverse
the order. The report checks all 13 saved PPM pairs, submitted work, upload
counts and GPU timestamps. The warm row pools six redraws and six edits.
`combined_ms` is the median of each frame's mask plus edge time.
`paired_saving_ms` is the median of the reference edge time minus those two
costs for the corresponding frame. Positive values favour the experiment.
Inspect total GPU time too. These fixed-size captures include a separate CPU
readback for image verification and do not measure interactive frame rate.

### Housing T2 measurement

On Intel integrated graphics (ARL, Mesa 25.2.8, desktop GL 4.6),
`framingkit/examples/housing-t2-m3.hxd` supplied 3,717 parts per copy.
These medians pool 24 warm frames per size across two runs with reversed
order at 960×720 and one sample. GPU times are milliseconds. The experimental
edge column includes mask construction.

| Copies | Original edges | Experimental edges | Original total GPU | Experimental total GPU |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 2.64 | 2.38 | 9.95 | 9.97 |
| 10 | 8.96 | 7.92 | 23.51 | 21.47 |
| 100 | 52.41 | 48.08 | 151.42 | 155.13 |

All 13 saved image pairs matched in each run. Edge work took less time in
both warm runs at every size. Whole-scene GPU time improved consistently only
at ten copies. Orbit and zoom results changed direction with run order.
Keep this path experimental.

### GPU instance compaction

Use the same comparison command with `NKSCENE_REPEAT_REFERENCE=indirect`.
Build NativeKit with its Linux desktop GL indexed indirect draw support.
The experiment requires compute, buffer readback, storage buffers and GPU
timers. An unsupported renderer fails the comparison explicitly. The standard
editor continues to submit direct draws.

The trial reuses the visible ID tiles. One compute workgroup per stroke batch
projects each instance's face-edge bounds and keeps instances whose expanded
rectangle could contain a matching ID or background. Unknown bounds, blended
materials, near-camera crossings and large rectangles stay visible. The shader
preserves instance order and writes one indexed command per batch. It uses
the ordinary stroke shader. Draw count stays constant, even for empty batches.

The renderer mirrors stroke instances in a contiguous buffer and patches the
changed range on edits. It also needs a second buffer for compacted instances.
The first capture at each size reads the commands back **after** the timed
capture for validation. No draw waits for a CPU visibility decision.
`indirect.csv` records submitted and retained instances and triangles.
The profiler's `passWork` still counts submitted work before compaction.

Run `compare_tiles.py` with fresh directories as above. It checks the audit
against submitted triangles, image equality, GPU timings and unchanged redraw
uploads. The combined edge time includes both compute passes. Driver scheduling
can move costs across timestamp boundaries, so also compare total GPU time
and `render_ms` in `frames.csv`, which includes CPU preparation and readback.

On the same Intel desktop GL setup, two runs in opposite order matched all
13 saved image pairs each. Both audits gave identical counts. The table shows
first-frame edge triangle counts and median milliseconds over 24 warm frames
per size, with control and trial measured together within each run.

| Houses | Submitted → retained triangles | Edge GPU | Total GPU | Capture including readback |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 311,248 → 132,976 | 3.38 → 4.68 | 8.12 → 11.61 | 12.66 → 15.75 |
| 10 | 1,259,408 → 784,944 | 7.77 → 7.11 | 19.18 → 19.84 | 24.72 → 25.29 |
| 100 | 9,566,320 → 7,417,024 | 37.66 → 33.40 | 110.95 → 106.82 | 122.66 → 123.33 |

At 100 houses both runs saved GPU time, but the capture time changed direction
with run order. Reported buffer bytes rose from 132.7 MB to 204.2 MB.
A single edit uploaded 71,728 bytes instead of 16,384, including updated batch
metadata. Unchanged redraws uploaded zero bytes. Keep the experiment opt-in.
The next useful test would reuse existing instance storage and compact only
indices, avoiding the extra copy of each surviving transform.

### Navigating the Pataias site

Use the benchmark build with a fresh output directory and no reference mode.

```sh
export NKSCENE_REPEAT_DIR=$(mktemp -d)
NKSCENE_REPEAT_NAVIGATION=1 NKSCENE_REPEAT_PASSES=1 app/run-built.sh \
  --frames=8 --capture-dir="$NKSCENE_REPEAT_DIR/desktop" \
  --project="$PWD/framingkit/examples/housing-t2-m3.hxd"
python3 scenekit/scene_render/bench/navigation.py "$NKSCENE_REPEAT_DIR" \
  > "$NKSCENE_REPEAT_DIR/summary.csv"
```

This route assumes the dimensions, orientation and metre scale of the T2.
It reuses the 100-house scene, plan and GPU executor for 65 captures. It
starts with a cold site view and four stationary redraws, then zooms toward
one house, orbits it, pans inside the living area and inspects an oblique
slice of the south wall. A second interior pan tests a 9 m far plane. This
is a diagnostic control that may discard visible objects through openings.

The report pairs `navigation.csv` with `100.jsonl` by frame number. Each
12-frame move has a separate entry row and medians for the next 11 frames.
Candidates count parts reconsidered during culling. Visible counts
include objects hidden behind walls. Triangles count work across all passes.
Refresh time measures updating the render plan. Capture time includes resource
synchronization, GPU work and synchronous readback. The GPU and synchronization
columns overlap capture time. Total time adds only refresh and capture.

The detail camera targets a tall, narrow element with the approximate depth of
the 153 mm south wall core, using geometry bounds rather than semantic IDs.
The route fails if it cannot find that target. The two interior pans save
per-frame RGB differences to `room_comparison.csv`. The last column counts
pixels where at least one channel changes by more than eight levels. Changing
the depth range can also affect depth precision. Even a very small difference
is not evidence that clipping is safe for other views.

One Intel desktop GL run with 371,700 parts at 960 × 720 ended the zoom with
exactly 3,717 parts in the frustum. The following medians exclude transition
frames. Timings are milliseconds and vary with machine load.

| View | In frustum | Edge GPU | Total GPU | Refresh + capture |
| --- | ---: | ---: | ---: | ---: |
| Orbit | 3,925 | 7.91 | 19.80 | 56.87 |
| Living area | 72,162 | 298.40 | 368.77 | 535.96 |
| Living area, 9 m control | 1,559 | 6.68 | 10.40 | 36.74 |
| Wall detail | 16 | 0.08 | 0.42 | 3.43 |

The two living-area images differed at every step. Between 183 and 631 pixels
per frame changed by more than eight levels. Keep the full viewing range.
A useful follow-up is to test conservative occlusion of groups behind opaque
walls before submitting edges, with openings and partially visible groups
retained. Compare against the full-range route for image correctness.

### Hierarchical stroke visibility

Add `NKSCENE_REPEAT_OCCLUSION=1` to the navigation command above. This
desktop GL compute experiment runs the same 65-frame route twice and writes
the ordinary route under `control/`. Use `NKSCENE_REPEAT_REFERENCE_LAST=1`
in another fresh directory to reverse order. Allow about 360 MB for the raw
captures per comparison. The same `navigation.py` command now checks every
RGBA byte, visibility counts and readback coverage before reporting timings.

For perspective views, the visible-surface pass supplies the exact pick IDs
seen through doors, windows and other gaps. The compute shader marks one
root per 1,024 IDs and one leaf per 32 IDs. Empty roots let the reader skip
all 32 leaves. A separate 8 × 8 tile grid records background pixels. A
face-identified edge can still be visible on a silhouette, so any instance
whose padded screen bounds touch a background tile remains eligible.
Blended, masked and unclassified strokes keep their ordinary draws.

The CPU reads the current frame's bitsets, then scans eligible stroke
instances and submits contiguous surviving runs from the original buffers.
`hidden_strokes` counts skipped stroke instances, not individual segments.
`empty_groups` counts ID blocks across the whole plan, including offscreen
parts. The visibility readback is additional to the final image readback.
The trial leaves surface draws, picking, the far plane and orthographic
views unchanged. It does not change production editor behaviour.

Two paired Intel desktop GL runs in opposite orders matched all 130 RGBA
pairs. In both runs the full-range living area pan went from 43,184,768
to 782,592 edge triangles per frame (medians excluding the transition).
The median skipped count was 55,768 stroke instances. The visibility buffer
was 91,116 bytes per perspective frame.

| Run order | Full-range refresh + capture, control → trial | Short range, control → trial |
| --- | ---: | ---: |
| Control first | 399 → 278 ms | 33 → 39 ms |
| Trial first | 1,415 → 269 ms | 180 → 39 ms |

Control timings varied substantially. The reduction in submitted work was
repeatable, but these tests cannot establish a typical interactive speedup.
Keep the path experimental, especially for smaller views where synchronization
can cost more than the saved edge work.

### Testing surface rejection and visibility without CPU readback

Use the paired navigation command above with one of these values for
`NKSCENE_REPEAT_OCCLUSION`. Each trial compares against the ordinary renderer
at the same camera positions. Give every run a fresh directory.

| Value | Stroke selection | Opaque surface selection | Visibility readback |
| --- | --- | --- | --- |
| `1` | CPU draw ranges | Unchanged | Yes |
| `surfaces` | CPU draw ranges | CPU draw ranges | Yes |
| `gpu` | Vertex shader | Vertex shader | No |

The surface test requires a single sample and an opaque material that
participates in the ID pass. Geometry with alternative levels of detail
keeps its ordinary surface draw because the ID pass uses full detail.
Keep testing around silhouettes, overlapping faces and thin openings.
A simplified occluder can expose a part hidden by the full-detail ID pass.

The GPU variant reads the same visibility buffer directly from each vertex
shader. It places rejected vertices outside clip space. If the ID pass has
background, strokes also check the tiles around each segment and keep long
or ambiguous spans. The renderer still submits the original triangles.
Consequently GPU-mode profiler triangle counts are input counts and CPU
rejection counters stay zero. The experiment removes the intermediate
visibility readback. The benchmark still reads the final image for comparison.

Both variants matched their own controls on all 65 frames each on Intel
desktop GL. Over the 11 continuing full-range pan frames the CPU variant
skipped a median 45,406 surface instances. Shaded surface triangles dropped
from 21,405,754 to 8,561,674 and edge triangles from 43,184,768 to 782,592.
The prepass still renders its original geometry. The GPU variant avoided
the 91,116-byte visibility transfer while submitting the original draw counts.

Under heavy system load the median refresh plus capture time was 1,802 to
1,280 ms for CPU filtering and 1,933 to 1,815 ms for GPU filtering, each
relative to its own control. The shaded pass alone did not get faster in
either run. These figures compare combined edge and surface rejection to
the ordinary renderer. They do not isolate an incremental speedup over
edge-only rejection. Keep both variants opt-in pending controlled timings.

### Reducing visibility prepass work

Use the paired navigation command with `NKSCENE_REPEAT_OCCLUSION=prepass`
to compare against ordinary rendering. Use `prepass-surfaces` to enable
CPU surface and edge filtering on both sides and isolate the incremental
effect of prepass culling. Use a fresh directory for each comparison.
Allow about 760 MB per pair. Run `navigation.py` on the parent directory.

In perspective views the CPU builds a new 8 × 8 pixel tile depth map from
nearby opaque meshes with at most 32 triangles. Only meshes whose source
positions match the pick geometry are eligible occluders. Each tile must
lie wholly inside one front-facing triangle with a half-pixel margin.
Its depth bound comes from that triangle's farthest vertex. The shortlist
uses a 12 m origin distance along the viewing axis in this fixture. It only
selects potential occluders and does not limit rendering distance.

The test uses the bounds of packed geometry and stroke endpoints. It keeps
parts with unknown bounds, near or far plane crossings, depth ties and
uncovered tiles. Surviving instances draw in their original order. Exact
selection passes bypass this test. The benchmark writes the prepass IDs,
subelements and floating-point surface distance to each `.prepass` file
after timing. The checker compares all three buffers at every perspective
frame as well as all final RGBA captures. These audit reads do not guide
visibility decisions.

`prepass_cpu_ms` measures CPU coverage construction and draw range selection.
`prepass_ms` measures GPU work during the visible surface pass. Neither
alone measures the change in overall latency. The total includes both.

On the 371,700-part Intel GL route both comparisons matched all 65 RGBA
images and all 24 sets of prepass targets each. During the continuing
full-range room pan, median prepass triangles fell from 22,607,204 to
1,563,758 (93.1%). The test rejected 54,101 instances per frame at median.

| Other filtering | Prepass CPU cost | Prepass GPU, control → trial | Total, control → trial | Short-range total, control → trial |
| --- | ---: | ---: | ---: | ---: |
| Ordinary, control first | 12.53 ms | 26.76 → 7.34 ms | 599 → 549 ms | 41.62 → 47.27 ms |
| CPU edges and surfaces, trial first | 11.54 ms | 23.72 → 3.72 ms | 269 → 228 ms | 36.26 → 37.13 ms |

These are separate paired runs. Whole-frame timings include unrelated load
and synchronous image capture. The smaller view saved less GPU time than
the CPU coverage cost in both runs. Keep the experiment opt-in and test
workload-based activation before enabling it in the editor.

### Camera updates and instance uploads

With `NKSCENE_REPEAT_NAVIGATION=1` and `NKSCENE_REPEAT_PASSES=1`, set
`NKSCENE_REPEAT_OCCLUSION` to one of the following values. Both runs use
the same CPU surface, edge and prepass filters. The control queries the
previous and current frustums separately and rebuilds affected batches.

- `frustum` visits both views in a single spatial tree traversal. It skips
  subtrees fully inside both views or outside both views. The compiler
  checks changed membership, edited bounds and unbounded parts. This
  traversal also runs in ordinary builds.
- `camera` adds a benchmark-only test that retains the original instance
  buffers and splits draws at gaps between visible instances. This requires
  a static scene, stable pick IDs and an initially visible copy of each
  instance. It retains the full allocation even when most parts leave the
  view. Upload totals also include unrelated resources.

Run `python3 scenekit/scene_render/bench/navigation.py "$NKSCENE_REPEAT_DIR"`
for each pair. Use a fresh directory with `NKSCENE_REPEAT_REFERENCE_LAST=1`
to reverse the order. The checker compares the camera matrices, triangle
totals, visibility counts, all 65 RGBA frames and all 24 perspective
prepass captures. Phase medians exclude the first frame of each movement,
which appears in its own entry row.

On the 371,700-part T2 scene the two `camera` runs produced identical
work counts in either order. These are medians during continuous motion.

| Movement | Candidates before → after | Upload bytes before → after | Draws before → after |
| --- | ---: | ---: | ---: |
| Zoom | 43,155 → 18,357 | 2,447,680 → 0 | 3,481 → 14,668 |
| Orbit | 4,229 → 538 | 369,600 → 0 | 3,498 → 11,172 |
| Room | 74,587 → 4,457 | 7,229,484 → 91,116 | 3,705 → 15,895 |
| Short-range room | 1,621 → 141 | 238,572 → 91,116 | 1,161 → 2,042 |

Room refresh fell from 96 to 7 ms with the control first and from 116 to
8 ms in reverse order. Zoom refresh increased in both pairs. System load
varied substantially, especially during the reverse run. The extra draws
make retaining fragmented ranges a poor default. A future experiment could
pack visible instance indices into one contiguous list per batch and
measure the cost of looking up transforms in the vertex shader.

In the isolated `frustum` pair all 65 frames retained the same draw counts,
triangle totals and upload bytes. Median room refresh fell from 85.9 to
8.9 ms. Whole-frame results varied across movements under load, so these
measurements support a reduction in CPU culling work only.

### Compact visible instance lists

Set `NKSCENE_REPEAT_OCCLUSION=gather` with the navigation and pass flags
above. Both sides use the single traversal and identical coverage filters.
Both paths use the renderer's normal CPU batch metadata. The control
uploads affected batch ranges. The trial stores one GPU source record per
part in dense pick ID order and skips regular instance page allocation.
A layout change uploads a list of visible 32-bit IDs in draw order.
A compute shader copies their 96-byte records into a contiguous vertex
stream before the first graphics pass. The final workgroup uses zero IDs
for padding. Draws, including section caps and contours, use offsets into
this stream.

Transform and highlight deltas patch source records by pick ID, including
offscreen parts. A layout-preserving edit reuses the ID list and dispatches
the gather again. This still copies the entire visible set on the GPU.
A full rebuild or a changed item count recreates the source and index
buffers. The draw buffer grows to the next power of two, bounded by the
scene size. It shrinks below quarter occupancy with a floor of 1,024
records or the scene size for smaller scenes. This limits reallocation
during small camera movements.

The experiment needs desktop GL compute support. The compute pass runs
before the graphics timers, so use whole-frame time to evaluate its cost.
NativeKit counts the capacity of newly created buffers in upload bytes,
including allocation of an empty output buffer. Live buffer bytes are
relative to the renderer before each copy of the scene was created.
They exclude images, driver overhead and transient peaks within a frame.

Run the paired check with

```sh
python3 scenekit/scene_render/bench/navigation.py --gather "$NKSCENE_REPEAT_DIR"
```

This also requires equal culling candidate counts and draw counts at every
frame and lower median uploads during zoom, orbit and the full room pan.

For the edit test, also set `NKSCENE_REPEAT_EDITS=1` before launch and
use `--edits` in place of `--gather`. The scene transaction moves the
part with the largest horizontal bounding rectangle in the first house
on frame 3 and restores it on frame 4. On frame 18 the same part moves
from outside the view to the central house, then returns on frame 19.
Each transaction must patch exactly one instance without rebuilding the
plan. The checker verifies that the stationary site edit changes pixels,
restoring the part reproduces the original image, and each stationary
edit uploads exactly one record.

On the 371,700-part T2 edit route all 65 final images and all 24 prepass
captures matched the ordinary renderer byte for byte. Draw counts and
triangles matched on every frame. Moving and restoring one part at the
site view each cost 96 uploaded bytes, down from 16,384 each.

| Live benchmark buffers | Ordinary | Gather with fixed output | Gather with adaptive output |
| --- | ---: | ---: | ---: |
| Full site | 126.61 MiB | 155.26 MiB | 155.26 MiB |
| Room, frame 37 | 93.16 MiB | 155.51 MiB | 133.48 MiB |
| Detail, frame 65 | 86.04 MiB | 155.51 MiB | 121.57 MiB |

The earlier gather prototype added 69.48 MiB on top of ordinary instance
pages at the site view. Skipping those pages reduced the measured site
overhead to 28.64 MiB. The source still holds every part in close views.

Total reported uploads on this edit route were 318.97 MB for ordinary
batching, 177.88 MB for fixed output and 207.27 MB for adaptive output.
The last figure includes resizing. Entering the room cost 12.96 MB with
adaptive output versus 7.18 MB for ordinary batching. Continuing the pan
cost 0.38 MB versus 7.21 MB per frame at median. Keep this mode opt-in
while evaluating memory and latency on representative editing workloads.
