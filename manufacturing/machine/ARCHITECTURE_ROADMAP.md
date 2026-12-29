# MachineKit Architecture Roadmap (Post-ADR-006)

> For the current package tiers and why each package is separate, see [ARCHITECTURE.md](ARCHITECTURE.md). This file is the extraction history and the plan; `machinekit-sizing` and `machinekit-electrical`, named below, have since been folded into `machinekit-drive` and into `machinekit-power` / `machinekit-document`.

> Grounded in the live import-graph audit of `manufacturing/machine/haxe/src/machinekit/` (originally 38 subdirectories, 929 `.hx` files, 111,686 LOC), `RESTRUCTURE_PLAN.md` (MK0–MK10), and ADR-006 (`materia-component`, `machinekit-core`, `materia.project.authoring`, `machinekit.authoring`, `std.units`).
>
> **MK3 Milestone (Stage 0):** Extracted `machinekit-milling` (77 files, 8,402 LOC) and `machinekit-pressbrake` (82 files, 4,997 LOC) — **159 files / 13,355 pre-extraction LOC (12.0% of the monolith)** — into standalone Layer 6 packages with zero circular dependencies, decentralized recipe registration, and zero workspace lint findings.
>
> **MK3b Milestone (Stage 1A):** Extracted all 6 zero-cycle pure-leaf domains — `machinekit-printing` (12 files, 1,240 LOC), `machinekit-routing` (12 files, 899 LOC), `machinekit-enclosure` (10 files, 847 LOC), `machinekit-foam` (5 files, 486 LOC), `machinekit-hydraulic` (4 files, 278 LOC), and `machinekit-guarding` (2 files, 103 LOC) — **45 files / 3,853 LOC (3,731 pre-extraction monolith LOC)** into standalone Layer 6 packages with decentralized `<Domain>Components.{register,registry,registerDefault}` registration & classification.
>
> **MK3c Milestone (Stages 2A, 2B, 2C):** Extracted all 6 single-edge near-leaf domains — `machinekit-operator` (27 files, 1,388 LOC, Layer 2 pure-data), `machinekit-electrical` (2 files, 629 LOC, Layer 6), `machinekit-hmi` (28 files, 2,641 LOC, Layer 6), `machinekit-pendant` (10 files, 1,534 LOC, Layer 6), `machinekit-hobbing` (23 files, 2,120 LOC, Layer 6), and `machinekit-extrusion` (14 files, 1,704 LOC, Layer 6) — **104 files / 10,016 LOC (9,885 pre-extraction monolith LOC)** by cutting the three single-line seams (`MachineAssembly.derived()` `@:allow` → `machine.definition()`, `FoundationIntegrity` `is TableHousing` → `PrecisionMountFacet`, and `MotedisCatalog` → `SupplierExtrusions.{geometryPartId,productForPartId}`).
>
> **MK3d Milestone (Stages 2D & 3):** Extracted `machinekit-welding` (26 files, 3,002 LOC, Layer 6) and `machinekit-tooling` (44 files, 9,959 LOC, Layer 6) — **70 files / 12,961 LOC (12,346 net monolith LOC removed)** — while **retiring `"machinekit.welding"` from `[lint.allow] split-packages`** (moving `GantryWelderBlueprint` into `machinekit-core/src/machinekit/component/` while keeping its `"machinekit.welding.gantry-welder"` descriptor ID), breaking `structural/{StructuralFrame,WeldedFrame}` → `welding` via `Weldment.{ofStructuralFrame,seamsOfStructuralFrame,requireStructuralJoints,ofWeldedFrame,seamsOfWeldedFrame}`, breaking the `structural`/`design` ↔ `tooling` cycle by keeping source-casting insert-anchor/planar-contact geometry in `machinekit.structural` and moving `castingReview` + `InsertAnchorReview` + decentralized `ToolingComponents.{register,registry,registerDefault}` into `machinekit-tooling`.
>
> **MK3e Milestone (Stage 4 — Leaf & Mid-Tier Domain Cut):** Extracted **8 Layer 6 packages** — `machinekit-robotics` (54 files, 5,943 LOC), `machinekit-gantry` (11 files, 2,721 LOC), `machinekit-screwdriving` (21 files, 1,605 LOC), `machinekit-pneumatic` (18 files, 1,580 LOC), `machinekit-cover` (7 files, 1,224 LOC), `machinekit-document` (5 files, 1,188 LOC), `machinekit-control` (12 files, 821 LOC), and `machinekit-vision` (5 files, 357 LOC) — **133 files / 15,439 LOC (15,237 net monolith LOC removed)** with zero cycles by: moving generic fluid CAD helpers (`manifold`, `rod`, `front`, `port`, `chamferedBox`) into `materia.machine.fluid.FluidBodies`; replacing `assembly`/`component` upward concrete checks with `ControllerCabinetFacet`, `DigitalSensorFacet`, `GearboxPocketFacet`, and `materia.machine.component.RobotFlangeFacet`; moving generic `MachinedPlate` (`GantryPlate` typedef) into `machinekit.structural` and `RoutedCableChain` (`GantryCableChain` typedef) into `machinekit.motion`; adapting `AxisBuilder` in `WayCover.install` and replacing `@:allow(materia.machine.enclosure.cover.WayCoverMount)` with `BoltedFace.clampedRecord`; and decentralizing `PneumaticComponents`, `ControlComponents`, `CoverComponents`, `VisionComponents`, and `RoboticsComponents`.
>
> **MK3f Milestone (Stage 5 — Substrate & Lower-Layer Domain Cut):** Extracted **6 lower-layer packages strictly below `machinekit`** — `machinekit-catalog` (`bomschema`, `cache`, `catalog`, 16 files, 1,080 LOC), `machinekit-component` (`component`, `sensing`, plus `machinekit.contracts` canonical contracts, 81 files, 6,185 LOC), `machinekit-standard` (`standard`, 32 files, 2,775 LOC), `machinekit-fluid` (`fluid`, 12 files, 340 LOC), `machinekit-power` (`power` + `PowerSupply`, 24 files, 1,434 LOC), and `machinekit-transmission` (`transmission`, 26 files, 3,622 LOC) — **191 files / 15,436 LOC (15,123 net monolith LOC removed)** with zero cycles and zero `split-packages` exemptions by: adding `MetricThreadCatalog` in `machinekit-catalog` for `MountingFace`/`MountingHoles`; isolating canonical cross-domain contracts (`Diagnostic`, `ElectricalRatings`, `DeviceHousing`, `MotorDrive`, `AxisMotor`, `MotorDriver`, `FluidContracts`) into `machinekit.contracts` with backward-compatible typedef aliases in `assembly`/`power`/`motion`/`fluid` (avoiding wildcard import ambiguity); moving domain recipe parsers out of `ComponentRecipeSupport` into `LeadScrewThread`, `BearingFit`, `ClearanceFitTools`, and `TimingPulley`; adding `FrameMath.{orient,frameKey}` and structural `BeltPath`/`BeltCouplingEntry` contracts in `BeltStretch`/`BeltElasticity`; relocating the 4 assembly-coupled transmission helpers (`GearPair`, `RadialPinionAssembly`, `ScrewStretch`, `TransmissionResolver`) into `machinekit.assembly`; and converting `MachineKitComponents` to lazy thread-safe `registerBuiltinProvider` hooks registered by `StandardComponents`, `FluidComponents`, `PowerComponents`, `TransmissionComponents`, and `MachineAssembly` (`MachineKitBuiltins`).
>
> **MK3g Milestone (Stage 6 — Final 4 Packages & Monolith Breakup Complete!):** Extracted the final **4 standalone domain packages** — `machinekit-design` (`design` contracts/policies/checks, 7 files, 672 LOC, Layer 7), `machinekit-drive` (`motion` components & drive catalogs, `rootPackage = "machinekit.motion"`, 105 files, 14,632 LOC, Layer 8), `machinekit-sizing` (`sizing`, 3 files, 291 LOC, Layer 9), and `machinekit-structural` (`structural`, `fem`, plus assembly/foundation design verifiers, `LinearAxis`, `RadialPinionAssembly`, and `StructuralComponents`, 72 files, 11,163 LOC, Layer 11) — **187 files / 26,758 LOC** (plus 3 catalog files `HzMotionCatalog`/`HzMotionData`/`RbkMountData` moved to `machinekit-catalog` and 5 substrate files `Diagnostics`/`AxisDriveBuilder`/`GroundStock`/`BlockBracket`/`MachinedPlate` moved to `machinekit-component`; **27,505 net monolith LOC removed**). With `machinekit` now scoped strictly to `rootPackage = "machinekit.assembly"` (**1 single cohesive subdirectory, 67 files, 15,248 LOC**), the MachineKit monolith breakup is **100% complete**: **34 standalone packages extracted** (889 files / 98,904 LOC across extracted packages; **96,438 net monolith LOC removed = 86.3% reduction** from the original 111,686 LOC / 38 subdirs monolith), strict bottom-up DAG, and **0** `split-packages` exemptions!

---

## 1. Dependency Map & LOC Breakdown

### 1.1 Existing MachineKit Package Topology (`materia.workspace.toml`)

Workspace `[layering]` orders packages strictly bottom-up (dependencies may only point to strictly lower layers):

| Layer | MachineKit / Adjacent Packages | Role |
|---:|---|---|
| 0 | `core/*` (`materia-component`, `materia-material`, `materia-spatial`, `materia-supply`, …) | Pure-data contracts, materials, math, ADR-006 `Blueprint` / `ComponentDescriptor` |
| 1 | `materia-project`, `materia-gear`, `machinekit-actuator`, `machinekit-core` | Pure-data schemas, actuator data, ADR-006 MachineKit blueprints (`ServoBlueprint`, `XyzStageBlueprint`, `GantryWelderBlueprint`) |
| 2 | `manufacturing/*` (`materia-fabrication`), `machinekit-operator` *(1,388 LOC)*, `machinekit-panels`, `materia-collision` | Kernel-free manufacturing/tooling data, operator profiles/wire protocol, panel layouts |
| 3 | `materia-cad`, `materia-collision-native` | OCCT B-Rep modeling, Coal/V-HACD collision |
| 4 | **`machinekit-catalog`** *(1,792 LOC)* | Shared caches (`Memo`/`Memos`), supplier catalogs, `MetricThreadCatalog`, `HzMotionCatalog`/`RbkMountData`, `BomSchema` |
| 5 | **`machinekit-component`** *(6,515 LOC)* | `MachineComponent`, `ComponentRegistry`, `Bom`, `ManufacturingRoute`, `GroundStock`, `BlockBracket`, `MachinedPlate`, `MountingFace`, `BoltedFace`, `machinekit.contracts` (`Diagnostics`, `AxisDriveBuilder`, …), `sensing` facets |
| 6 | **`machinekit-standard`** *(2,775 LOC)*, **`machinekit-power`** *(1,434 LOC)*, **`machinekit-fluid`** *(340 LOC)* | ISO/DIN fasteners/bearings/keys, electrical power & supplies, shared fluid bodies/manifolds/rods |
| 7 | **`machinekit-transmission`** *(3,622 LOC)*, **`machinekit-design`** *(672 LOC)* | Timing belts/pulleys/elasticity/stretch, spur & helical gears/racks/pinions, sprockets; design requirements, interfaces, geometry checks, threaded-hole policies |
| 8 | **`machinekit-drive`** *(14,632 LOC, `machinekit.motion`)* | Linear rails, ball/lead screws, servos, steppers, bearings, couplings, cable chains, scales, switches (`MotionComponents`) |
| 9 | **`machinekit-sizing`** *(291 LOC)* | Linear drive sizing, rack drive sizing, crash protection |
| 10 | **`machinekit`** *(1 subdir: `assembly`, 67 files, 15,248 LOC, `rootPackage = "machinekit.assembly"`)* | Cohesive assembly kernel: `MachineAssembly`, `AxisBuilder`, `AssemblyIntegrity`, `JointFasteners`, `AssemblyPreview`, `Adr006Bom`, `MachiningOverlay`, `BlueprintIntegrityBridge`, modular sub-assemblies |
| 11 | **`machinekit-structural`** *(11,163 LOC)* | Castings, foundations, insert anchors, frames, tubes, linear mounts, `LinearAxis`, `RadialPinionAssembly`, `AssemblyDesignChecks`, `AssemblyFemExport`, `StructuralComponents` |
| 12 | **`machinekit-tooling`** *(9,959 LOC)*, **`machinekit-milling`** *(8,402 LOC)*, **`machinekit-robotics`** *(5,943 LOC)*, **`machinekit-pressbrake`** *(4,997 LOC)*, **`machinekit-welding`** *(3,002 LOC)*, **`machinekit-gantry`** *(2,721 LOC)*, **`machinekit-hmi`** *(2,641 LOC)*, **`machinekit-hobbing`** *(2,120 LOC)*, **`machinekit-extrusion`** *(1,704 LOC)*, **`machinekit-screwdriving`** *(1,605 LOC)*, **`machinekit-pneumatic`** *(1,580 LOC)*, **`machinekit-pendant`** *(1,534 LOC)*, **`machinekit-printing`** *(1,240 LOC)*, **`machinekit-cover`** *(1,224 LOC)*, **`machinekit-document`** *(1,188 LOC)*, **`machinekit-routing`** *(899 LOC)*, **`machinekit-enclosure`** *(847 LOC)*, **`machinekit-control`** *(821 LOC)*, **`machinekit-electrical`** *(629 LOC)*, **`machinekit-foam`** *(486 LOC)*, **`machinekit-vision`** *(357 LOC)*, **`machinekit-hydraulic`** *(278 LOC)*, **`machinekit-guarding`** *(103 LOC)*, `machinekit-robot`, `machinekit.authoring`, `machines/**` | Leaf & mid-tier machine-tool, robotics, gantry, screwdriving, pneumatic, cover, document, control, vision, casting tooling, welding, HMI/pendant, extrusion & service domains, robot scene/controls, `.assembly.hxon` authoring bridge |
| 13 | `cadbridge` | CAD ↔ simulation/process bridge |
| 14 | `machinekit-motion`, `cadbridge-process` | Motion bridge (`machinekit.motionbridge`) |
| 15 | `machinekit-process`, `cadbridge-bim` | Process/mission execution (`welding`, `pressbrake`, `screwdriving`, `assembly`, `guard`, `program`) |
| 16 | `machinekit-testing` | Test support fixtures |

### 1.2 Full 38-Subdir Audit (Pre-MK3 Baseline → Post-MK3 State)

An AST/import scan across all 929 `.hx` files in `manufacturing/machine/haxe/src/machinekit/` reveals two distinct coupling mechanisms:

1. **Centralized registry coupling (`component/MachineKitComponents.hx` + `ComponentClassification.hx`)**: Previously imported 27 of 38 subdirectories solely to register built-in `ComponentType` recipes into `MachineKitComponents.standard()`. Decoupling registration into each domain's `*Components.register(registry)` (as done for `MillingComponents` and `PressBrakeComponents`) eliminates all registry-only reverse edges.
2. **Non-registry SCC (Strongly Connected Component)**: **Completely resolved in Stage 6 (MK3g)!** Every one of the 38 original subdirectories now resides in its own single-responsibility layered package (`machinekit` retains solely `machinekit.assembly` — 67 files, 15,248 LOC — on top of **34 standalone packages** extracted across MK3 through MK3g, with 0 circular dependencies and 0 `split-packages` exemptions).

| Subdir | Status | Files | LOC | Non-Reg In-Deg | Out-Deg (internal) | Classification & Key Incoming Coupling |
|---|---|---:|---:|---:|---:|---|
| `milling` | **Extracted (`machinekit-milling`)** | 77 | 8,380 | 0 | 13 | Pure leaf (MK3) |
| `pressbrake` | **Extracted (`machinekit-pressbrake`)** | 82 | 4,975 | 0 | 4 | Pure leaf (MK3) |
| `motion` | **Extracted (`machinekit-drive`)** | 105 | 14,632 | 0 | 4 | Layer 8 (`machinekit.motion` rootPackage; assembly-level `ErobActuator`/`PrecisionRotaryAxis`/`PurchasedRotaryTable`/`ScrewLinearModule` in `assembly`; `AxisDriveBuilder` contract; MK3g) |
| `assembly` | **Focused core (`machinekit`)** | 67 | 15,248 | 0 | 6 | Layer 10 cohesive assembly kernel (`rootPackage = "machinekit.assembly"`; `HzMotion*`/`RbkMountData` in `catalog`; `LinearAxis`/`RadialPinionAssembly` in `structural`; MK3g) |
| `tooling` | **Extracted (`machinekit-tooling`)** | 44 | 9,959 | 0 | 5 | Pure leaf (MK3d; source-casting insert-anchor/planar-contact geometry kept in `structural`) |
| `structural` | **Extracted (`machinekit-structural`)** | 72 | 11,163 | 0 | 5 | Layer 11 castings, foundations, insert anchors, frames, linear mounts, `LinearAxis`, `RadialPinionAssembly`, `AssemblyDesignChecks`, `AssemblyFemExport` (`GroundStock`/`BlockBracket`/`MachinedPlate` canonicalized in `component` with structural typedefs; `StructuralComponents`; MK3g) |
| `robotics` | **Extracted (`machinekit-robotics`)** | 54 | 5,943 | 0 | 3 | Layer 6 (`GearboxPocketFacet` & `component.RobotFlangeFacet`; MK3e) |
| `component` | **Extracted (`machinekit-component`)** | 81 | 6,185 | 0 | 1 | Layer 5 substrate (`MachineComponent`, `ComponentRegistry`, `Bom`, `ComponentFacet`, `machinekit.contracts`; MK3f) |
| `transmission` | **Extracted (`machinekit-transmission`)** | 26 | 3,622 | 0 | 3 | Layer 7 belts, pulleys, gears, racks, sprockets (`GearPair`/`RadialPinionAssembly`/`ScrewStretch`/`TransmissionResolver` in `assembly`; MK3f) |
| `welding` | **Extracted (`machinekit-welding`)** | 26 | 3,002 | 0 | 3 | Pure leaf via `Weldment.*Frame` helpers; `machinekit.welding` retired from `split-packages` (MK3d) |
| `gantry` | **Extracted (`machinekit-gantry`)** | 11 | 2,721 | 0 | 2 | Layer 6 (`MachinedPlate` in `structural`, `RoutedCableChain` in `motion`; MK3e) |
| `standard` | **Extracted (`machinekit-standard`)** | 32 | 2,775 | 0 | 2 | Layer 6 ISO/DIN fasteners, bearings, bushings, keys, collars, retaining rings (MK3f) |
| `hmi` | **Extracted (`machinekit-hmi`)** | 28 | 2,641 | 0 | 4 | Pure leaf (MK3c) |
| `hobbing` | **Extracted (`machinekit-hobbing`)** | 23 | 2,120 | 0 | 6 | Pure leaf via `PrecisionMountFacet` (MK3c) |
| `extrusion` | **Extracted (`machinekit-extrusion`)** | 14 | 1,704 | 0 | 7 | Pure leaf via `SupplierExtrusions` (MK3c) |
| `screwdriving` | **Extracted (`machinekit-screwdriving`)** | 21 | 1,605 | 0 | 4 | Pure leaf (Layer 6; MK3e) |
| `pneumatic` | **Extracted (`machinekit-pneumatic`)** | 18 | 1,580 | 0 | 1 | Layer 6 via `FluidBodies.{manifold,rod}` (MK3e) |
| `pendant` | **Extracted (`machinekit-pendant`)** | 10 | 1,534 | 0 | 3 | Pure leaf via `machine.definition()` (MK3c) |
| `power` | **Extracted (`machinekit-power`)** | 24 | 1,434 | 0 | 2 | Layer 6 VFDs, supplies (`PowerSupply`), rectifiers, breakers, contactors, batteries (MK3f) |
| `operator` | **Extracted (`machinekit-operator`)** | 27 | 1,388 | 0 | 0 | Layer 2 pure-data leaf (`materia-project` only; MK3c) |
| `printing` | **Extracted (`machinekit-printing`)** | 12 | 1,240 | 0 | 3 | Pure leaf (MK3b) |
| `document` | **Extracted (`machinekit-document`)** | 5 | 1,188 | 0 | 2 | Layer 6 CadKit document bridge (`MachineKitDocuments`, `MachineKitRecipes`; MK3e) |
| `cover` | **Extracted (`machinekit-cover`)** | 7 | 1,224 | 0 | 1 | Layer 6 way covers (`AxisBuilderCoverMembers` adapter, `BoltedFace.clampedRecord`; MK3e) |
| `design` | **Extracted (`machinekit-design`)** | 7 | 672 | 0 | 2 | Layer 7 design requirements, interfaces, geometry checks, threaded-hole policy (`Diagnostics` in `contracts`; assembly/foundation verifiers in `structural`; MK3g) |
| `routing` | **Extracted (`machinekit-routing`)** | 12 | 899 | 0 | 3 | Pure leaf (MK3b) |
| `enclosure` | **Extracted (`machinekit-enclosure`)** | 10 | 847 | 0 | 6 | Pure leaf (MK3b) |
| `control` | **Extracted (`machinekit-control`)** | 12 | 821 | 0 | 1 | Layer 6 controllers & sensors via `ControllerCabinetFacet` / `DigitalSensorFacet` (MK3e) |
| `electrical` | **Extracted (`machinekit-electrical`), since folded into `machinekit-power` / `machinekit-document`** | 2 | 629 | 0 | 3 | Pure leaf (MK3c) |
| `cache` | **Extracted (`machinekit-catalog`)** | 3 | 486 | 0 | 0 | Layer 4 shared caches (`Memo`, `Memos`, `SoftMemo`; MK3f) |
| `catalog` | **Extracted (`machinekit-catalog`)** | 11 | 480 | 0 | 0 | Layer 4 catalog metadata, supplier indices, `MetricThreadCatalog` (MK3f) |
| `foam` | **Extracted (`machinekit-foam`)** | 5 | 486 | 0 | 3 | Pure leaf (MK3b) |
| `vision` | **Extracted (`machinekit-vision`)** | 5 | 357 | 0 | 1 | Layer 6 vision & calibration (`VisionComponents`; MK3e) |
| `sizing` | **Extracted (`machinekit-sizing`), since folded into `machinekit-drive`** | 3 | 291 | 0 | 2 | Layer 9 linear/rack drive sizing & crash protection (MK3g) |
| `fluid` | **Extracted (`machinekit-fluid`)** | 12 | 340 | 0 | 2 | Layer 6 shared fluid bodies, manifolds, rods, cylinder phase speeds (MK3f) |
| `hydraulic` | **Extracted (`machinekit-hydraulic`)** | 4 | 278 | 0 | 5 | Pure leaf (MK3b) |
| `guarding` | **Extracted (`machinekit-guarding`)** | 2 | 103 | 0 | 0 | Zero-dep pure leaf (MK3b) |
| `sensing` | **Extracted (`machinekit-component`)** | 2 | 70 | 0 | 0 | Layer 5 `CameraFacet` / `PlanarScannerFacet` facets (MK3f) |
| `bomschema` | **Extracted (`machinekit-catalog`)** | 1 | 67 | 0 | 0 | Layer 4 BOM wire schema `BomV1` (MK3f) |

†`standard` is only inside the SCC because `component` has 6 stray upward refs into `assembly`/`motion`/`structural`/`transmission`/`fluid`/`cover`; `standard` itself only calls `cache`, `catalog`, and `component`.

---

## 2. Status of `RESTRUCTURE_PLAN.md` (MK0–MK10)

Audit of the live codebase against the original MK0–MK10 plan:

| Phase | Scope | Status | Verified Evidence in Codebase |
|---|---|---|---|
| **MK0** | Typed `AssemblyJointType`, delete `RuntimePortIntent` & `machinekit.units` | **DONE** | `machinekit/units/` and `RuntimePortIntent.hx` deleted; `addMate`/`addConstraint` accept `AssemblyJointType`. |
| **MK1** | `ComponentRegistry` + per-domain `*Components` registration | **DONE** (extended in MK3) | `ComponentRegistry` is thread-safe (`include`, `classify`, `all`); `MachineKitAdditionalRecipes` deleted. MK3 decentralizes leaf registration so `MillingComponents` and `PressBrakeComponents` self-register and self-classify without core `machinekit` importing them. |
| **MK2 + MK3** | Hierarchical `include()`, single cached flatten, schema 10, delete `Frozen*` | **DONE** | `FrozenAssemblyDefinitions.hx` deleted; `MachineLevelRecord` and `EndEffectorDescription` landed. |
| **MK4** | Split `MachineAssembly` (1,656 LOC) into façade + subsystems | **DONE** | `MachineAssembly.hx` is now **465 LOC** delegating to `MechanicalAssembly`, `ServiceNetwork`, `DriveSystem`, and `AssemblyInventory`. |
| **MK5** | Typed `ComponentFacet` interface replacing `ComponentCapability` enum | **DONE** | `ComponentCapability.hx` deleted; `ComponentFacet` implemented across domains; `machinekit.sensing` created; `component` core no longer imports `welding`. |
| **MK6** | Structured `ComponentValue` (`Vector`, `List`, `Record`) | **OPEN** | `ComponentValue.hx` still has only `Number`, `Integer`, `Boolean`, `Token`, `Unset`; `SteppedShaft` and `RoutedHose` still encode JSON inside `Token`. Superseded/aligned with ADR-006 `std.expression.Value` in `materia-component`. |
| **MK7** | Extract `machinekit-robot` (`RobotScene`, `EndEffectorControls`) | **DONE** | `manufacturing/machine/robot/haxeon.toml` (`machinekit-robot`, Layer 6) landed. |
| **MK8** | Welding split: process → `machinekit-process`, hardware stays | **PARTIAL** | Welding *process* lives in `manufacturing/machine/process/haxe/machinekit/process/welding/`; `Weldment` / `WeldmentSeams` remain in `machinekit.welding` (imported by `structural/{StructuralFrame,WeldedFrame}.hx`). |
| **MK9** | Mechanical renames (`machinekit.motion` → `machinekit.drive`, etc.) | **OPEN** | Deferred until package decomposition settles so callers do not churn twice. |
| **MK10** | Unified `AssemblyIntegrity` check across machines | **DONE** | `materia.machine.assembly.AssemblyIntegrity` landed and wired into smoke/example suites. |

---

## 3. Six Foundational Post-ADR-006 Shifts

ADR-006 introduces kernel-free component descriptors (`materia-component`), pure-data blueprints (`machinekit-core`), fixed-grammar `.assembly.hxon` documents (`materia.project.authoring`), and typed physical units (`std.units`). MachineKit's post-ADR-006 architecture pivots around six shifts:

### Shift 1 — Blueprint Unification (`materia.component.Blueprint` ↔ `MachineComponent`)
- **Today:** Two parallel worlds coexist:
  - Pure-data ADR-006 descriptors in `machinekit-core` (Layer 1: `ServoBlueprint`, `XyzStageBlueprint`, `GantryWelderBlueprint`) emitting `materia.component.Blueprint` (`FeatureGraph`, `HxonPart`, `PinnedAsset`, `SubAssembly`, `BlueprintPort`, `BlueprintFacet`, `ComponentDiagnostic`).
  - ~240 legacy OCCT-coupled `MachineComponent` / `ComponentType` recipes in `machinekit` (Layer 5), bridged outward via `materia.machine.document.RecipeBlueprintAdapter`.
  - Pure-data ADR-006 blueprints in `machinekit-core` live under their own `machinekit.blueprints` and `machinekit.mechanisms` namespaces (`machinekit.facets` for shared facets), retiring `[lint.allow] split-packages` completely (0 workspace-wide allowlist exceptions).
- **Target:** Every component exposes a pure-data `ComponentDescriptor` producing a `Blueprint` (no OCCT handles required for parameter validation, BOM, port frames, or facet inspection). Geometry materialization moves to a single CadKit/host evaluator over `BlueprintBody`. Legacy `MachineComponent` subclasses gradually become thin wrappers or migrate directly to `machinekit-core` blueprints, retiring `RecipeBlueprintAdapter`.

### Shift 2 — Pure Machining Overlay
- **Today:** Machined modifications (drilled mount holes, tapped patterns, bearing bores, counterbores, frame cutouts) are frequently baked into ad-hoc component subclasses (`MillPanel`, `MountDrilledPlate`, `EnclosureCutPanel`, `BoltedFace`) or imperative CAD mutation helpers.
- **Target:** Represent secondary machining (holes, pockets, threads, datum faces, fastener cutouts) as a pure-data overlay attached to a base stock/part `Blueprint` or assembly interface. The base part keeps its stock identity and BOM provenance, while the machining overlay drives both B-Rep subtraction (via CadKit) and CAM/process planning (`materia-fabrication`, `materia-cam`, `materia-toolpath`) without coupling base component libraries to fabrication domains.

### Shift 3 — Package Decomposition (Monolith → Layered Zero-Cycle Kits)
- **Today:** Core `machinekit` still holds 98.3k LOC across 36 subdirectories (down from 111.7k LOC after MK3's extraction of `machinekit-milling` and `machinekit-pressbrake`). Any edit in a leaf domain triggers wide rebuilds across unrelated machines and tests.
- **Target:** Decompose into strictly layered packages enforced by `haxeon lint --only layering,split-packages,no-compat`:
  - **Layer 1 (`machinekit-core`, `machinekit-actuator`)**: Pure-data blueprints, facets, catalogs, and specifications (zero OCCT).
  - **Layer 4 (`machinekit-component`, `machinekit-standard`)**: Core component runtime, `ComponentRegistry`, `Bom`, standard fasteners/bearings/keys.
  - **Layer 5 (`machinekit` assembly kernel)**: Minimal `MachineAssembly` (`MechanicalAssembly`, `ServiceNetwork`, `DriveSystem`, `AssemblyInventory`), `AssemblyIntegrity`, `JointFasteners`, `AssemblyPreview`.
  - **Layer 6 (domain & fabrication leaves)**: `machinekit-milling`, `machinekit-pressbrake`, `machinekit-tooling`, `machinekit-hobbing`, `machinekit-welding`, `machinekit-hmi`, `machinekit-printing`, `machinekit-routing`, `machinekit-enclosure`, `machinekit-foam`, `machinekit-screwdriving`, `machinekit-robot`, etc., each registering its own recipes via `*Components.register(registry)`.

### Shift 4 — `.assembly.hxon` ↔ `MachineAssembly` Bridge
- **Today:** `materia.project.authoring.ComponentAssembly` parses and evaluates `.assembly.hxon` (`use`, `param`, `variant`, `occurrence`, `mate`, `joint`, `pattern`) into `ResolvedOccurrence` + `Blueprint` graphs, and is the only assembly document the desktop editor opens. Programmatic machines (`BenchMill`, `PressBrake`, `FlexsplineHobber`, `RobotWelder`) still construct `MachineAssembly` directly in Haxe.
- **Target:** Provide a clean bidirectional projection between `ComponentAssembly` (`.assembly.hxon`) and `MachineAssembly`:
  - `ComponentAssembly → MachineAssembly` lowers resolved occurrences, mates, joints, transmissions, and service ports into the same `FlatAssembly` / `AssemblyDefinition` pipeline used by CadBridge, RobotKit, MotionKit, and MuJoCo.
  - Programmatic `MachineAssembly` factories can emit `.assembly.hxon` definitions (replacing legacy schema-10 JSON for authored assemblies) and share one BOM/validation/preview path.

### Shift 5 — `AssemblyIntegrity` & `JointFasteners` on Blueprints
- **Today:** `AssemblyIntegrity` (support reachability, rest interference, joint travel sweeps, derived allowed contacts) and `JointFasteners` (derived bolt/nut/washer stacks on mated connectors) operate exclusively on `MachineAssembly` + `MachineComponent` instances.
- **Target:** Factor the structural contract of `AssemblyIntegrity` and `JointFasteners` onto blueprint/occurrence ports, facets, and poses (`BlueprintPort`, `BlueprintFacet`, `BlueprintPose`) plus a pluggable geometry provider for solid contact/sweep queries. Both `.assembly.hxon` documents and programmatic `MachineAssembly` builds then run the exact same integrity and fastener-derivation checks without requiring legacy `MachineComponent` inheritance.

### Shift 6 — `std.units` Adoption
- **Today:** MK0 correctly removed the half-adopted `machinekit.units` wrapper library in favor of plain `Float` with unit-suffixed names, because Haxeon did not yet provide standard zero-cost quantity types. Haxeon now ships 16 typed physical units in `std.units` (`Length`, `Angle`, `AngularVelocity`, `Area`, `Current`, `Force`, `Frequency`, `Mass`, `Power`, `Pressure`, `Speed`, `Stiffness`, `Time`, `Torque`, `Voltage`, `Volume`).
- **Target:** Adopt `std.units.*` systematically at typed public boundaries — starting with ADR-006 `machinekit-core` blueprints, actuator/motor/transmission ratings (`Torque`, `AngularVelocity`, `Power`, `Stiffness`, `Force`, `Mass`), pneumatic/hydraulic specs (`Pressure`), and new leaf packages — eliminating silent mm/m and N·m/N·mm conversion bugs (such as the historical ball-screw stiffness unit bug guarded by `MillPartTests`) while keeping internal tight numerical loops zero-overhead.

---

## 4. Staged Extraction Roadmap (100% Complete!)

Every stage below is ordered by real dependency edges from the audit so that every extraction maintains a strict DAG with zero `split-packages` exemptions.

| Stage | Target Package(s) | Subdirs Included | Files | LOC | Prerequisite Seam(s) to Cut | Target Layer |
|---|---|---|---:|---:|---|---:|
| **0 (Done — MK3)** | `machinekit-milling`, `machinekit-pressbrake` | `milling`, `pressbrake` | **159** | **13,355** | Decentralized `MillingComponents` & `PressBrakeComponents` registration/classification | 6 |
| **1A (Done — MK3b)** | `machinekit-printing`, `machinekit-routing`, `machinekit-enclosure`, `machinekit-foam`, `machinekit-guarding`, `machinekit-hydraulic` | `printing`, `routing`, `enclosure`, `foam`, `guarding`, `hydraulic` | **45** | **3,853** | Decentralized `<Domain>Components.{register,registry,registerDefault}` registration & classification (`hydraulic` preserves `machinekit.pressbrake.hydraulic-*` recipe IDs for schema compatibility) | 6 |
| **2A (Done — MK3c)** | `machinekit-operator`, `machinekit-electrical`, `machinekit-hmi`, `machinekit-pendant` | `operator`, `electrical`, `hmi`, `pendant` | **67** | **6,192** | Removed `@:allow(materia.machine.pendant.PendantMachine)` in `MachineAssembly.hx` (`PendantMachine` uses `machine.definition()`); `machinekit-operator` placed in Layer 2 (`materia-project` only), `machinekit-pendant-native` decoupled from `machinekit`; decentralized `HmiComponents` & `PendantComponents` | 2 / 6 |
| **2B (Done — MK3c)** | `machinekit-hobbing` | `hobbing` | **23** | **2,120** | Added `PrecisionMountFacet` (`machinekit.component`) on `TableHousing`, replacing `is materia.machine.hobbing.TableHousing` in `FoundationIntegrity.hx`; decentralized `HobbingComponents` | 6 |
| **2C (Done — MK3c)** | `machinekit-extrusion` | `extrusion` | **14** | **1,704** | Moved `geometryPartId` / `productForPartId` from `MotedisCatalog` into `SupplierExtrusions`; decentralized `ExtrusionComponents` | 6 |
| **2D (Done — MK3d)** | `machinekit-welding` | `welding` | **26** | **3,002** | Moved frame weldment helpers to `Weldment.{of,seamsOf,require}Structural/WeldedFrame`, breaking `structural/{StructuralFrame,WeldedFrame}` → `welding`; moved `GantryWelderBlueprint` to `machinekit-core/src/machinekit/component/`, retiring `"machinekit.welding"` from `split-packages`. | 6 |
| **3 (Done — MK3d)** | `machinekit-tooling` | `tooling` | **44** | **9,959** | Moved source-casting insert-anchor & planar-contact geometry (`InsertAnchorGeometry`, `InsertAnchorHardware`, `InsertAnchorPatternSolver`, `InsertAnchorCadReview`, `SourceSteel`, `PlanarContactCad`, `FoundationJointContacts`) into `machinekit.structural`; moved `FoundationIntegrity.castingReview` → `FoundationToolingAdapter.castingReview`, split `InsertAnchorReview.{review,reviewMold}` into `machinekit-tooling`, decentralized `ToolingComponents.{register,registry,registerDefault}`, and removed `@:allow(machinekit.tooling)` reverse-package annotations. | 6 |
| **4 (Done — MK3e)** | `machinekit-pneumatic`, `machinekit-control`, `machinekit-cover`, `machinekit-vision`, `machinekit-robotics`, `machinekit-gantry`, `machinekit-screwdriving`, `machinekit-document` | `pneumatic`, `control`, `cover`, `vision`, `robotics`, `gantry`, `screwdriving`, `document` | **133** | **15,439** | Moved shared fluid CAD helpers (`manifold`, `rod`, `front`, `port`, `chamferedBox`) to `materia.machine.fluid.FluidBodies`; added `ControllerCabinetFacet`, `DigitalSensorFacet`, `GearboxPocketFacet`, and moved `RobotFlangeFacet` into `machinekit.component`; moved `MachinedPlate` (`GantryPlate` typedef) into `machinekit.structural` and `RoutedCableChain` (`GantryCableChain` typedef) into `machinekit.motion`; replaced `AxisBuilder implements CoverMembers` with `AxisBuilderCoverMembers` adapter in `WayCover.install` and `@:allow(materia.machine.enclosure.cover.WayCoverMount)` with `BoltedFace.clampedRecord`; decentralized `PneumaticComponents`, `ControlComponents`, `CoverComponents`, `VisionComponents`, and `RoboticsComponents`. | 6 |
| **5 (Done — MK3f)** | `machinekit-catalog`, `machinekit-component`, `machinekit-standard`, `machinekit-fluid`, `machinekit-power`, `machinekit-transmission` | `bomschema`, `cache`, `catalog`, `component`, `sensing`, `standard`, `fluid`, `power`, `transmission` | **191** | **15,436** | Added `MetricThreadCatalog` in `machinekit-catalog`; extracted canonical cross-domain contracts into `machinekit.contracts` (`Diagnostic`, `ElectricalRatings`, `DeviceHousing`, `MotorDrive`, `AxisMotor`, `MotorDriver`, `FluidContracts`) with typedef re-exports; moved recipe token parsers from `ComponentRecipeSupport` to `LeadScrewThread`/`BearingFit`/`ClearanceFitTools`/`TimingPulley`; added `FrameMath.{orient,frameKey}` and structural `BeltPath`/`BeltCouplingEntry`; relocated `GearPair`/`RadialPinionAssembly`/`ScrewStretch`/`TransmissionResolver` into `assembly`; converted `MachineKitComponents` to lazy `registerBuiltinProvider` hooks. | 4–7 |
| **6 (Done — MK3g)** | `machinekit-design`, `machinekit-drive`, `machinekit-sizing`, `machinekit-structural`, slimmed `machinekit` (`assembly`) | `design`, `motion`, `sizing`, `structural` (leaving `machinekit` = `assembly` only) | **187** *(+8 relocated)* | **26,758** *(+1,042)* | Moved `HzMotionCatalog`/`HzMotionData`/`RbkMountData` to `machinekit-catalog`; moved `Diagnostics` & `AxisDriveBuilder` into `machinekit.contracts`, `MountingFace.EDGE_DIAMETERS`, and `GroundStock`/`BlockBracket`/`MachinedPlate` into `machinekit-component` (with structural typedef aliases); placed `machinekit-design` (L7), `machinekit-drive` (`machinekit.motion`, L8, relocating `ErobActuator`/`PrecisionRotaryAxis`/`PurchasedRotaryTable`/`ScrewLinearModule` into `assembly`), `machinekit-sizing` (L9), focused `machinekit` (`rootPackage = "machinekit.assembly"`, L10), and `machinekit-structural` (L11, including `LinearAxis`, `RadialPinionAssembly`, `AssemblyDesignChecks`/`FoundationJoint*`, and `StructuralComponents`). | 7–11 |

### Cumulative Monolith Reduction Trajectory

| Milestone | Monolith LOC Remaining | Cumulative Extracted | Reduction |
|---|---:|---:|---:|
| Pre-MK3 baseline (38 subdirs) | 111,686 | 0 | 0% |
| **After Stage 0 (MK3 — landed)** | **98,285** | **13,355** | **12.0%** |
| **After Stage 1A (MK3b — landed)** | **95,056** *(30 subdirs)* | **17,086** *(17,252 w/ reg)* | **15.3%** |
| **After Stages 2A–2C (MK3c — landed)** | **85,304** *(24 subdirs)* | **26,971** *(27,268 w/ reg)* | **24.1%** |
| **After Stages 2D & 3 (MK3d — landed)** | **72,958** *(22 subdirs)* | **38,728** *(40,229 extracted)* | **34.7%** |
| **After Stage 4 (MK3e — landed)** | **57,759** *(14 subdirs)* | **53,927** *(55,668 extracted)* | **48.3%** |
| **After Stage 5 (MK3f — landed)** | **42,753** *(5 subdirs)* | **68,933** *(71,104 extracted)* | **61.7%** |
| **After Stage 6 (MK3g — COMPLETE)** | **15,248** *(1 subdir: `assembly`, 67 files)* | **96,438** *(98,904 extracted across 34 packages)* | **86.3%** |

---

## 5. Conventions & Verification Gate for Every Extraction

Every extraction stage MUST satisfy:
1. **Unidirectional layering:** Package placed in `materia.workspace.toml` `[dependencies]` and `[layering]` with `haxeon lint --only layering,split-packages,no-compat --workspace materia.workspace.toml` reporting **0 findings**.
2. **No `split-packages` exemptions:** Move the entire Haxe namespace (`rootPackage = "machinekit.<domain>"`) into its new package directory (`manufacturing/machine/<domain>/haxe/machinekit/<domain>/`).
3. **Decentralized recipe registration:** Export `<Domain>Components.register(registry)` (idempotent via `registry.include` + `registry.classify`), `<Domain>Components.registry()`, and `<Domain>Components.registerDefault()`.
4. **CI guardrails clean:**
   - `haxeon lint --only no-unwrap,no-checked-cast,no-unsafe-cast,no-private-access,no-access-escape --workspace materia.workspace.toml`
   - `python3 tools/checks/check-manifest-coverage.py`
   - `python3 tools/check-robotkit-packages.py`
   - `python3 tools/checks/check-immediate-geometry.py` (updating moved paths in `tools/checks/immediate-geometry-baseline.json` without raising ceilings)
   - `haxeon fmt --check` and `haxeon lint` on all touched/moved packages.
