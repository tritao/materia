# Fidelity acceptance (SF6, printer portion)

**Verdicts.** Full 20 mm printer cube passes the same deposited-volume, retained
volume, bounding-box and fitted-hole checks as device execution. The geometric
oracle is shared, with its existing 2% feed-volume, 200 µm outer-bound, 300 µm
hole-diameter and 200 µm hole-center limits unchanged. Kinematic is a separate
named case (`printer-cube-kinematic`), not a replacement for the existing device,
force, sag, shaping or tracking cases. The short tab still passes on Test and
Physical, including the unchanged derived-stretch comparison. The frozen SF0
ledger is unchanged.

**Full cube.** Planned motion is 905.184361181 s, excluding two explicitly assumed
zero-time input waits. Deposited volume is 2809.745 mm³ for 2810.050 mm³ fed;
2789.490 mm³ remains inside the cube. Bounds in millimetres are
[99.9992, 99.9450, -0.00493] to [120.0007, 119.9957, 20.0084]. The fitted hole is
6.02970 mm across and 21.38 µm off its CAD center. Final contouring produces
13,056,408 vertices. No thermal/contact-dependent cycle time is claimed.

| Measurement | SF0 device/Test cube | Kinematic cube + joined final mesh |
|---|---:|---:|
| Process wall time | 406.42 s | 401.56 s |
| Process CPU time | 526.00 s | 408.75 s |
| Peak process RSS (GNU time, KiB) | 2,259,548 | 3,918,460 |

This is a historical reference, not a matched A/B speedup claim. SF0 includes
thermal/device execution and omits the final joined contour; Kinematic explicitly
assumes the waits and also builds the full export mesh. Replay takes 362.18 s,
geometry validation plus contouring brings that to 370.01 s (contouring 4.97 s).
Process totals also include project/model/program preparation and disposal.
A pre-contour sample of VmHWM was 1,109,224 KiB; it is a sample, not the final
replay peak. Joining the 13-million-vertex mesh adds substantial memory; the
editor publishes chunks instead. Do not extrapolate this joined-export peak to
an entire large-part editor preview or describe it as bounded by planner lookahead.
A ten-second perf sample attributes approximately half of counted cycles to the
existing polynomial-merge certification and about 6% to shaping. No planner,
certification tolerance or clock was changed for these checks.

**Live editor chunk publication.** The same full cube also passes with
`KINEMATIC_CUBE_CHUNKED=1`: `present()` runs throughout replay, using the normal
0.25 s simulated-time contour refresh and real scene geometry uploads. Final
publication drains before checking that material chunks exist (500 chunks).
Planned time is exactly 905184361181 ns; bead count, volume, bounds and hole fit
match the joined-export run exactly. This is headless scene publication, without
viewport drawing or frame pacing. The output's `vertices=0` means no joined mesh
was requested, not that the chunks are empty.

| Measurement | Joined export | Live editor chunks |
|---|---:|---:|
| Process wall time | 401.56 s | 409.35 s |
| Process CPU time | 408.75 s | 721.53 s |
| Peak RSS (KiB) | 3,918,460 | 7,149,948 |

Live replay/publication takes 393.11 s, final publication drains in 4.52 s,
and the geometry oracle plus replay/publication totals 406.70 s. The process
measurement excludes compilation and the heavy-run queue (8 GiB cap, 2 GiB
headroom margin); it includes preparation and disposal. These sequential runs
are not a controlled performance A/B. Repeated live contouring and publication
are additional work; chunking alone demonstrably does **not** establish lower
peak memory. Allocation/retention attribution and reducing the 6.82 GiB peak
remain open before claiming large-part editor readiness. No tolerances, planner
clocks or production rendering code were changed for this measurement.

**Other checks.** The complete editor suite passes (45.08 s process wall,
32.29 s CPU, 1,567,924 KiB peak RSS on this run). Replay contracts pass 329
assertions including intrinsic boundary metadata. The real editor deposition
case verifies stock/contour creation, removal of future material on rewind,
identical volume/bead counts after irregular forward scrubs, final mesh
publication and Physical Play admission. Material sampling uses a fixed program
clock, preserving existing planner times. Raw summaries and historical provenance
are in [the printer measurement record](fidelity-printer-geometry.json).

**Remaining SF6.** Suite-wide wall/RSS comparisons, attribution/reduction of live editor
chunk-publication memory, and the pellet printer's large-part geometry/short
Physical sections remain. The pellet checks need the PL fixtures; PL8/PL12 keep
that dependency. Other process adapters are added when their timed programs need
preview; unsupported programs continue to fail explicitly. No PL1 or new example
behavior is introduced by this printer acceptance work.
