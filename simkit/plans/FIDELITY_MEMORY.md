# Printer preview memory (SF6)

**Cause and decision.** Owned Haxe `Bytes` used external `calloc` payloads, but
HashLink saw only their small finalizer wrappers. Contour refreshes could therefore
accumulate old buffers before collection. Preserve native buffer storage and view
ownership; charge payload allocation/release to an external-memory ledger, include
live external bytes in heap/trigger diagnostics, and collect at ordinary GC
safepoints. No production forced GC, allocator tuning, mesh coarsening or tolerance
change. GC-backed storage experiments failed the full cube and were discarded;
no experimental FFI or storage changes are retained.

| Full cube, live headless editor publication | Before accounting | After accounting |
|---|---:|---:|
| Process peak RSS (KiB) | 5,516,196 | 4,016,052 |
| Process wall (s) | 359.44 | 446.61 |
| Process CPU (s) | 647.98 | 704.59 |
| Replay including ongoing publication (s) | 350.32 | 405.44 |

Peak RSS falls **27.2%**, from 5.26 to 3.83 GiB (the original copied-buffer run
was 6.82 GiB). These are sequential observations under shared machine load,
including preparation/disposal; wall/CPU are not a controlled speedup claim.
After accounting this run reports 503 MiB of GC-accounted heap, which now includes
external Bytes; older heap-only figures excluded that storage. The editor suite
passes at 588,940 KiB peak, 62.08 s wall / 33.46 s CPU on this run.

**Unchanged verdict.** Both cubes have exactly 905184361181 planned ns, 346907
beads, 500 final chunks, 13,056,408 vertices and 470,030,688 stock-stream bytes.
Volume, deposited/fed material, bounds and fitted hole match exactly. The shared
geometry oracle and material cadence are unchanged. Test/Physical short tabs,
preview/rewind acceptance, the full editor suite, Haxeon format (1092 files),
547 core tests and the software FFI boundary stress gate pass. The native
regression checks accounting, zeroing, view lifetime and automatic retirement of
an unrooted 128 MiB buffer at the next ordinary allocation. Its unchanged-runtime
control fails.

**Attribution limits.** Separate diagnostic traces record all allocations at
least 64 KiB by immediate native caller and sample smaller allocations at 1/1024;
small-allocation totals are estimates, not precise ownership counts. Baseline
samples identify up to 1.50 GB in large owned Bytes allocations. A sample with
2.47 GB of malloc-used memory also retains 1.38 GB freed in allocator arenas.
The final accounted trace samples up to 1.98 GB malloc-used with 0.92 GB
free in arenas; at that sample, large owned Bytes account for 0.96 GB.
These are diagnostic snapshots, not the acceptance process peak.
Other large live allocations belong to SceneKit streams/vertices/indices,
stock/contour arrays and trajectory buffers. Current stock streams are only one
part of resident memory: SceneKit owns upload copies and the allocator retains
freed space. Samples occur every 30 s and are not the process RSS peak; their
components must not be summed across different times. Headless publication
excludes viewport drawing/GPU memory. No old-snapshot leak or constant large-part
RSS bound is claimed. Raw summaries, source hashes and completed-trace samples
are in [the attribution record](fidelity-memory-attribution.json).

**Local publication dependency.** HashLink
`2fc282253fed199cafee0b9707ed14dee74c7b86` (`fidelity-external-bytes-rebased`) precedes
Haxeon `804f0bc8d5bac9210c37e62068fc2a2d5d66b895` (`fidelity-byte-storage-rebased`), then
Materia's pin. HashLink's configured origin still names an old local worktree;
its declared fork URL is `https://github.com/tritao/hashlink.git`. Nothing was pushed.

## Execution and background allocation budgets

External Bytes payloads remain in global allocation pressure and statistics.
A whole-process native-buffer profile of the mill attributes 2.395 GB to the
contour worker and 38.9 MB to the calling thread, including startup. The large
sizes match position, normal, colour and index streams. A global counter mixes
these asynchronously scheduled frame buffers into a per-execution-tick budget.

Use `hl.Gc.currentThreadAllocated()` for the mill/router's unchanged 80 KB
execution-thread limits, and report `totalAllocated()` over the same interval
alongside it. Both counters include owned external buffers; frees do not reduce
the cumulative counters. The mill measures 34,422 bytes per execution tick and
358,213 bytes per tick across all threads. Allocation behaviour, contour refresh,
geometry and physics are unchanged. Native Release/Debug tests cover small and
large managed allocations, external payloads and concurrent-thread isolation;
a global-counter substitute fails. The existing external-pressure/lifetime probe
still passes. See [the allocation record](fidelity-execution-allocations.json).
