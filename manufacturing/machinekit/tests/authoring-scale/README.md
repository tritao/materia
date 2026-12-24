# Mechanical assembly authoring benchmark

Run from the Materia root with the Linux Haxeon host and CadKit OCCT environment used for MachineKit tests. The runner needs GNU time and stdbuf. It builds once and launches a fresh HashLink process per size. Keep this opt-in because it exercises full CAD regeneration.

```sh
machinekit/tests/authoring-scale/run.sh
SKIP_BUILD=1 machinekit/tests/authoring-scale/run.sh --local
SKIP_BUILD=1 machinekit/tests/authoring-scale/run.sh --replay 1000
SKIP_BUILD=1 machinekit/tests/authoring-scale/run.sh 2000
```

The defaults are 100 and 1,000 occurrences. Supply sizes of six or more after the optional flags. Rebuild after changing code. A failed stage exits nonzero and stops the series.

## Workload

[AuthoringScale](src/AuthoringScale.hx) generates an HXON grid from the [motor mount](../authoring/motor-mount.hxon). Each mount has one motor, one plate, four screws and five fixed mates. Spare screws fill the remaining slots. A 1,000-part run has 166 mounts, four spares and 830 mates.

- The shared edit changes plate thickness from 6 to 8 mm. The screw formula changes every screw from 10 to 12 mm.
- `--local` changes the first motor to a compatible shorter model. With multiple mounts the original model remains in use, adding one definition and one BOM line.
- `--replay` times another projection of the same edited snapshot after its validated graph has been consumed. The original CAD is closed first so both attempts have one live document alongside the new one. The benchmark checks the replayed output too. This measures rebuilding from an accepted snapshot without the editor history machinery.

Load includes parsing and validation. Project creates the initial CAD document. Edit changes the HXON snapshot and validates the candidate. Regenerate projects the candidate while the first CAD document remains live for rollback. Add edit and regenerate for the time to stage a change. The benchmark excludes desktop rendering and history publication.

Verify and reverify run separately. They check unique occurrence IDs, member and relationship counts, motor models, plate thicknesses, screw lengths, mounted tip depths and BOM quantities. Each check reports the CAD definition count and actual definition evaluations for that document. Process peak RSS includes the runtime and native libraries. Total elapsed time also includes contract compilation, input generation, checks and teardown.

## CAD document generation

On the development host, temporary timers around the original writer measured 16,434 ms for regeneration of 4,096 parts. CadKit spent 6,226 ms creating the assembly scope and 1,336 ms writing relationships. Another 5,982 ms elapsed outside the writer, including solving, applying final placements and clearing history. These timings cover whole phases and do not isolate individual allocations.

- [Document](../../../cadkit/haxe/src/cadkit/parametric/Document.hx) updates ordered records and ID lookups in place. Insertions and removals change an observable count, and public enumeration still returns independent arrays. [Assembly tests](../../../cadkit/haxe/tests/AssemblyDocumentsSmoke.hx) check tracked lookup after a same-count replacement, cancellation, undo, redo and record order.
- [AssemblyDocuments](../../../cadkit/haxe/src/cadkit/parametric/AssemblyDocuments.hx) assigns the construction pose before registering each new instance. [RecipeAssembly](../../authoring/src/RecipeAssembly.hx) publishes solved placements together in one transaction. This lets CadKit traverse dependencies once for the full set of placement edits.

| Edit | Parts | Earlier staging ms | Current staging ms | Current regeneration ms |
| --- | ---: | ---: | ---: | ---: |
| Shared | 1000 | 1570 | 890 | 783 |
| Local | 1000 | 1763 | 769 | 696 |
| Shared | 4096 | 18645 | 4515 | 3927 |

Shared 1,000-part figures are medians of three fresh processes per version. Current staging samples were 923, 890 and 881 ms. The local run includes a separate replay check, which took 680 ms. The 4,096-part comparison uses one run per version without replay. A second optimized 4,096-part run took 4,972 ms to stage. Both verified 3,410 mates and three geometry evaluations per projection. Timings vary with host load and exclude desktop rendering.

## Fastener construction and clearance checks

A temporary trace of a shared 1,000-part edit measured 2,210 ms creating 668 screw occurrences and 2,263 ms in assembly validation. Of the latter, 2,199 ms went into socket collision geometry for 664 temporary screws. Each mounted screw prompted a plate clearance lookup that built a complete second screw.

[MotorPlate](../../haxe/src/machinekit/assembly/MotorPlate.hx) now reads medium clearance directly from the catalog. [SocketHeadCapScrew](../../haxe/src/machinekit/standard/SocketHeadCapScrew.hx) keeps up to 64 sets of socket ring vertices in MachineKit's bounded memo. The key uses exact head diameter, head height, socket size and socket depth. Each instance owns a copy of the vertices and builds the shank for its own thread and length. Native solids are closed after extracting the vertices.

| Edit | Parts | Edit ms | Regenerate ms | Staging ms | Replay ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shared | 100 | 58 | 104 | 162 | 105 |
| Shared | 1000 | 139 | 1288 | 1427 | 1192 |
| Local | 1000 | 167 | 1596 | 1763 | 2134 |
| Shared | 4096 | 855 | 19543 | 20398 | 22235 |

These are single runs with replay enabled. Three additional fresh 1,000-part shared runs without replay took 1,503, 1,915 and 1,570 ms to stage the change. The 4,096-part repeat took 18,645 ms. Timings vary with machine load. CAD projection now accounts for most of the delay. The following sections preserve earlier baselines for comparison.

## Baseline before solver changes

Linux x86-64, Intel Core Ultra 9 285H, development host, 2026-12-22. Single samples on a shared machine. Use these as scale estimates. Repeat on an idle host before comparing optimizations.

| Edit | Parts | Mates | Load ms | Project ms | Edit ms | Regenerate ms | Peak RSS KiB | Evaluations before → after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Shared | 100 | 80 | 640 | 638 | 608 | 639 | 315408 | 3 → 3 |
| Local | 100 | 80 | 605 | 715 | 495 | 715 | 315276 | 3 → 4 |
| Shared | 1000 | 830 | 6391 | 8682 | 9589 | 14361 | 316664 | 3 → 3 |
| Local | 1000 | 830 | 5654 | 6740 | 5877 | 7299 | 316168 | 3 → 4 |
| Shared | 2000 | 1665 | 15595 | 16324 | 14605 | 17191 | 399988 | 3 → 3 |

Host load varied substantially. An earlier shared run at 1,000 took 14.0 s to stage the change versus 24.0 s here. The local run took 13.2 s. These samples establish that even a single override takes seconds at this scale. They cannot establish a reliable speed ratio between edit modes.

Each projection evaluated one definition per distinct part configuration. A local change still goes through full validation and fresh CAD projection. Profile those stages before choosing a caching strategy or triggering regeneration on every keystroke.

## Default pose profiling

A temporary wall-clock trace of the original shared 1,000-part path measured these stages in milliseconds. Each column covers one call. The CAD writer measurement excludes the preceding solve. Other costs include parsing, engineering rules and placement publication.

| Stage | Load | Project | Edit | Regenerate |
| --- | ---: | ---: | ---: | ---: |
| Schema validation, binding checks and type construction | 19 | — | 36 | — |
| Build MachineAssembly | 2421 | 2215 | 2589 | 2587 |
| Solve default poses including graph derivation | 1253 | 1168 | 1219 | 1310 |
| Write CAD document | — | 3319 | — | 4170 |
| Whole call | 6079 | 6901 | 6504 | 8423 |

[MachineAssembly.solvedPoses](../../haxe/src/machinekit/assembly/MachineAssembly.hx) previously encoded and decoded the entire flat definition before constructing a state. The state took another snapshot through JSON. The first copy alone exceeded the default 16 MiB [writer limit](../../../haxeon/stdlib/std/wire/JsonWireWriter.hx) on the 4,096-part fixture, whose HXON source is 569,101 bytes.

[CompiledAssembly.solveDefaultPoses](../../../cadkit/haxe/src/cadkit/modeling/CompiledAssembly.hx) now validates a read-only view, checks closures and returns computed world frames. The model and state stay local to the call. Reusable states still snapshot caller-owned data. Explicitly supplied states and transport limits are unchanged.

### Measurements after removing both copies

Same development host. As above, each row is one sample. Shared staging at 1,000 took 11.76 s versus 14.93 s in the traced run. Host contention and instrumentation make the comparison approximate.

| Edit | Parts | Mates | Load ms | Project ms | Edit ms | Regenerate ms | Peak RSS KiB | Evaluations before → after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Shared | 100 | 80 | 472 | 605 | 475 | 569 | 315760 | 3 → 3 |
| Local | 100 | 80 | 877 | 939 | 757 | 689 | 315652 | 3 → 4 |
| Shared | 1000 | 830 | 4617 | 6281 | 4803 | 6954 | 316864 | 3 → 3 |
| Local | 1000 | 830 | 5815 | 7665 | 5085 | 7488 | 316868 | 3 → 4 |
| Shared | 4096 | 3410 | 22996 | 47039 | 25287 | 41079 | 581132 | 3 → 3 |

## Reusing the validated assembly

[RecipeDocument](../../authoring/src/RecipeDocument.hx) hands the validated graph to the first export. Further exports rebuild from the snapshot. [MotorMountAuthoring](../authoring/src/MotorMountAuthoring.hx) also forces a failed first write and checks that retry and independent exports succeed.

The replay rows compare two projections of the same edited snapshot in one process. Both keep one other CAD document live. Only the first uses the prepared graph. Each row is a single sample and timings vary with host load.

| Edit | Parts | Edit ms | Regenerate ms | Replay ms | Peak RSS KiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shared | 100 | 731 | 354 | 556 | 316880 |
| Shared | 1000 | 5043 | 3695 | 6066 | 317720 |
| Local | 100 | 461 | 336 | 508 | 316984 |
| Local | 1000 | 5673 | 4324 | — | 317772 |
| Shared | 4096 | 28930 | 36765 | — | 519544 |

For the shared 1,000-part edit, the prepared projection took 3.70 s and the replay took 6.07 s. Validation and editing took another 5.04 s. The 4,096-part run passed both output checks with three CAD definition evaluations each. The largest case still takes over a minute to stage a change.

## Capacity probes

Run separately. The first should complete. The second should reject the input during load.

```sh
SKIP_BUILD=1 machinekit/tests/authoring-scale/run.sh 4096
SKIP_BUILD=1 machinekit/tests/authoring-scale/run.sh 10000
```

- **4,096 occurrences and 3,410 mates** passed the initial and edited projections with three CAD definition evaluations each. This fixture reaches the occurrence limit. Other assemblies can still exceed byte limits during serialization.
- **10,000 occurrences and 8,330 mates** exceed both bounds in [AssemblyDefinitionCodec](../../../projectkit/src/materia/assembly/AssemblyDefinitionCodec.hx), which accepts up to 4,096 occurrences and 4,000 joints.
