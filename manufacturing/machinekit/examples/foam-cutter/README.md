# 4-Axis Hot-Wire Foam Cutter (R-E1330 Class)

A physical four-axis CNC hot-wire foam cutter modeled in MachineKit after the R-E1330 EPS cutter class:
two independent vertical towers on a 2,700 mm welded steel frame with 2,000 × 1,200 mm effective travel,
rack-and-pinion long axes (`x`, `u`), ball-screw vertical axes (`y`, `v`), insulated copper wire combs
supporting up to six parallel NiCr 80/20 wires with extension tension springs, Mach3-style combined
home/limit switches, drag chains with coupled half-speed folds, and an interlocked mains heater circuit.

## Architecture

- **Frame & Table (`FoamCutter.hx`)**:
  - `StructuralFrame` built from rectangular steel tubes (120 × 80 × 6 mm side beams, 80 × 80 × 4 mm legs
    and cross members) with welded rack ledges and a 2,200 × 1,300 × 40 mm birch-plywood table plus a
    rear block locating stop outside the wire travel envelope.
  - Supports comparing `WeldedSteel` against a `BoltedAluminium` T-slot extrusion alternative of the same
    outer envelope through `FrameAnalysis` (`FoamCutterChecks.frameStudy`).
- **Four Independent Axes (`x`, `y`, `u`, `v`)**:
  - Left (`-Y`) and right (`+Y`) carriages ride dual HGR15 rails driven by NEMA 23 steppers via module 1.5
    pinions on racks seated directly on the frame's welded ledges (`RackMount`).
  - Vertical columns carry dual HGR15 rails and SFU1605 ball screws (BK12/BF12 supports) moving the wire
    comb slides.
  - Drag chains (`CableChain`, `CableChainTrough`, `CableChainFold`) route axis cables with folds coupled
    at 0.5× travel through full homing overtravel.
- **Hot-Wire & Electrical Safety (`FoamCutterHeating.hx`)**:
  - Copper `WireComb` bars mount through 10 mm phenolic laminate insulators; right-side `TensionSpring`
    anchors also use phenolic posts. `AssemblyIntegrity` verifies electrical isolation (`electricallyApart`)
    between every live comb/spring and `"frame"`.
  - Mains feeds the `WireSupply` transformer (0–70 V, 15 A) in strict series through `isolator` →
    `contactor` → `regulator`. The contactor coil is held by `controller/output1` through the surface-mounted
    `EmergencyStopBox` carrying `machinekit.hmi.EmergencyStop`.
  - Foam jobs may round corners by `FoamCutterHeating.CORNER_TOLERANCE` (0.05 mm) so that the wire keeps moving over
    a faceted curve; a wire at rest melts a 3 mm wide pocket. On a real Mach3 the same distance has to be set as
    "CV Dist Tolerance" (see [HOT_WIRE_CONTROLLERS.md](../../../cnckit/HOT_WIRE_CONTROLLERS.md)).
  - Mach3-style homing: `x`/`u` home at the low end and `y`/`v` at the top end via `AxisSwitchRole.HomeAndLimit`,
    with dedicated far-end `Limit` switches sharing one cam flag per axis.

## Project Entrypoints (`materia.project.hxon`)

| Variant / Entrypoint | Function | Description |
| --- | --- | --- |
| `cutter` (default) | `FoamCutterPreview.cutter` | Four-axis machine inspection scene with a tapered-rectangle demo program. |
| `star` | `FoamCutterPreview.star` | 300 mm span 5-point star prism CAM job posted to Mach3 G-code on EPS stock. |
| `wing` | `FoamCutterPreview.wing` | 600 mm span swept/washed-out NACA 2412 wing panel CAM job posted to Mach3 G-code. |

## Verification

Build and run the standalone example checks (assembly integrity, weld seams, electrical isolation,
multi-wire spacing, structural frame budgets, and `star`/`wing` `SceneWireCutting` validation):

```bash
HAXEON_COMPILER_SERVER=0 ./haxeon/out/sdk/bin/haxeon run --manifest manufacturing/machinekit/examples/foam-cutter/haxeon.toml
```

All `FoamCutterChecks`, `FrameAnalysisTests`, and `AssemblyIntegrity` electrical-isolation tests are also
registered in `manufacturing/machinekit/tests/src/MachineKitSmoke.hx`.
