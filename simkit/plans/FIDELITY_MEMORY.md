# Printer preview memory (SF6)

**Cause and decision.** Owned Haxe `Bytes` used external `calloc` payloads, while
HashLink saw only their small finalizer wrappers. Contour refreshes could accumulate
old buffers before collection. Charge external allocation/release to the collector's
memory ledger and ordinary safepoint trigger; retain native buffer storage and view
ownership. No production forced GC, allocator tuning, coarsening, clock changes or
tolerance changes. GC-backed storage experiments failed and were discarded.

Single-chunk publication borrows immutable StockMesh byte streams until SceneKit
copies them instead of copying another Haxe upload buffer. Joined exports retain
concatenation/index rebasing but do not create unused upload buffers while harvesting.
Regression checks cover identity, indices and source preservation.

**Historical attribution.** Before/after records in
[fidelity-memory-attribution.json](fidelity-memory-attribution.json) observe live
headless-cube process RSS falling from 6.82 GiB (copied uploads), to 5.26 GiB
(borrowed streams), to 3.83 GiB (external pressure accounted). The last change is
27.2%. Those are pre-rebase observations under shared load, not a fresh-main
performance comparison. Geometry and the 905184361181 ns clock remain identical.
Large-allocation tracing identifies owned Bytes payloads, SceneKit uploads,
stock/contour arrays and trajectory buffers; allocator arenas retain substantial
freed space. Sampled call-site totals and allocator snapshots are not an exact RSS
decomposition and must not be summed across times. Failed heaptrack/interrupted
runs are excluded from acceptance.

**Rebased measurements.** Joined export peaks at 1994008 KiB process RSS /
2033401856 bytes enclosing-cgroup memory; live chunk publication at 4045188 KiB /
4149403648 bytes. These include preparation/disposal. The 500 chunks retain
470030688 stock-stream bytes and 13056408 vertices; SceneKit owns additional
upload copies. Headless results exclude viewport/GPU memory. No old-snapshot leak
or constant large-part RSS bound is claimed. Current clocks, geometry, timings and
Physical checks are in [FIDELITY_ACCEPTANCE.md](FIDELITY_ACCEPTANCE.md).

**Execution allocation budgets.** Global accounting must retain background Bytes
pressure, while the mill/router's unchanged 80 KB execution-tick limit measures
the calling thread with `hl.Gc.currentThreadAllocated()`. Report the process counter
alongside it; frees do not reduce cumulative allocation. Historical profiling
attributed 2.395 GB to contour work versus 38.9 MB to the caller, and measured
34422 bytes per execution tick versus 358213 across threads. The exact existing
limits, contour cadence and physics are unchanged. Native Release/Debug checks
cover managed/external allocations and thread isolation; substituting the global
counter fails. See [the allocation record](fidelity-execution-allocations.json).

**Runtime checks.** Fresh format, all 56 unit groups, 547 compiler/runtime contract
cases and Bytes/FFI stress pass. The native lifetime/pressure regression verifies
zeroing, borrowed views, balanced release and automatic retirement of an unrooted
128 MiB buffer at the next ordinary allocation; the unchanged-runtime control
fails. Asynchronous simulation builds propagate the acceptance boundary's
thread-local context and synchronize observations; worker tests reject Model-only
or insufficient-level construction. Neither fix changes simulated physical state.
Exact fresh-main traces and all inherited failures are recorded in the
[runtime verification](fidelity-runtime-verification.json) and
[paired suite ledger](fidelity-suite-comparison.json).

**Tending separation.** Lazy collision workspaces are already on main; no duplicate
implementation is replayed here. Reach/layout/certificate experiments and their
historical memory evidence are recorded with their preserved commit hashes in the
[tending plan](../../machinekit/examples/machine-tending/PLAN.md#follow-ups-separated-from-simulation-fidelity).
The experimental 128 mm layout was not production accepted. Its old-runtime
119 s interlock comparison does not establish fresh-main acceptance and is not a
current SF6 result. Main's newer tending behaviour and certificate are preserved.

**Publication.** HashLink's two additions are replayed on main pin `9c3c68c2`,
then Haxeon's two additions on main pin `c5492b4a`, then Materia's pin. The old
`6521c983`/`f90c2612` APIs were not present in those pins, so replay remains needed.
Exact final commits and refs are in [the runtime record](fidelity-runtime-verification.json).
Nothing is pushed as part of landing preparation.
