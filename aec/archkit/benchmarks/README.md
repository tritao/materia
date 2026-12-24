# ArchKit edit benchmark

From the Materia root run `haxeon/scripts/haxeon run --project aec/archkit/benchmarks -W error`. This uses the pinned host runtime and requires no desktop or solid modeller.

Each grid contains 4 m × 3 m rooms on one storey. Elements count spaces, generated walls and slabs. Each of five samples loads a fresh HXON document, measures all usable areas twice, then previews moving one shared edge by 100 mm. The program checks the original source and geometry, the cached result, the moved edge and the fixed far edge. It also reloads the edited source and compares the SVG drawing and usable area with the preview. The table shows medians in milliseconds on the development machine.

| Grid | Elements | Load | First area | Cached area | Divider preview | Full reload | Previous preview |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 5 × 5 | 110 | 3.533 | 0.349 | 0.001 | 1.314 | 3.553 | 4.918 |
| 10 × 10 | 420 | 10.403 | 1.256 | 0.002 | 3.684 | 10.427 | 14.873 |
| 20 × 20 | 1,640 | 38.533 | 5.077 | 0.010 | 13.042 | 37.132 | 101.660 |

The previous preview column comes from the original benchmark at `748c3621e`. Temporary timing probes on the original 20 × 20 grid showed roughly 23 ms for schema validation and typed projection combined, 22 ms for layout, 10 ms for wall construction and 41 ms for the network, joins and intersection checks. The expression evaluator already reused unchanged values.

Compare repeated runs on the same machine and build profile. These times depend on system load. The largest preview leaves about 3.6 ms of a 16.7 ms frame budget for all other work. This benchmark excludes UI drawing and solid recompute. It measures rectangular explicit spaces. Independent walls, promoted rooms and lock chains need separate performance measurements.

## Desktop observations

An isolated Linux desktop run used the 20 × 20 grid, a 1600 × 980 window, the default split plan and 3D workspace, and centreline display. A temporary timer around FloorPlanView.paint measured elapsed time spent preparing and recording the plan drawing. The timer excluded GPU submission and presentation. For each run the pointer stayed at (550, 500) while zooming six steps in, six out and six in again. Excluding the initial paint, the median of those 18 samples fell from 46.96 ms to 4.79 ms after batching rectangles and clipping offscreen objects. This is a local observation under variable machine load. It does not establish a sustained frame rate.

The first large desktop run failed during graphics buffer creation. Sharing centered geometry for recurring slabs and uncut walls allowed the complete grid to render. Models with many distinct meshes may still reach native resource limits. A 700 mm drag between rooms 129 and 130 produced widths of 4.7 m and 3.3 m. Undo and save restored the exact grid source. A second release through saving the resulting HXON took about 1.46 seconds, including a 150 ms input delay and polling at 100 ms intervals. Initial solid creation and committing the 3D changes remain separate costs from the interactive preview.

## Commit and undo with live solids

No automated benchmark covers this now: the harness that produced the numbers below has been removed. To repeat the edit by hand, write the 20 × 20 grid to a fresh directory and open it in the editor, with the desktop editor's native dependencies configured. Run from the Materia root:

```bash
tmp=$(mktemp -d)
ARCHKIT_GRID_OUTPUT="$tmp/grid.hxon" haxeon/scripts/haxeon run --project aec/archkit/benchmarks -W error
REFERENCE_EDITOR_WORKSPACE="$tmp/workspace.json" haxeon/scripts/haxeon run --project app -- --project="$tmp/grid.hxon"
```

The harness timed one commit, save and undo in milliseconds. Its five trials used one open 20 × 20 project. Each prepared a 700 mm move of room 129's east boundary before starting the timer. The checks compared the saved HXON with the candidate, counted projected walls and slabs, and verified exact source restoration on undo. Timing excluded initial load, preview, drawing and input latency.

| Local median of five trials | Commit | Undo |
| --- | ---: | ---: |
| Per-write dependency traversal and full volume checks | 989 ms | 1,032 ms |
| Batched traversal and reuse of verified outputs | 130 ms | 127 ms |

The baseline included temporary profiling probes. Both runs used the same grid and host profile. Save timings varied from 3 to 360 ms across the runs. The atomic save implementation was unchanged.

Repeating the desktop divider edit after batching and validation reuse took about 0.30 seconds from release to observing the saved file, including the same 150 ms input delay and 100 ms polling interval. The two saved widths were 4.7 m and 3.3 m. Undo followed by save reproduced the original grid byte for byte. This single desktop observation complements the five in-process samples.
