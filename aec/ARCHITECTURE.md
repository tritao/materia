# AEC Architecture

This document defines the package boundaries, dependency layers, and invariants for the `aec/` tree.

## Dependency layers

Packages depend strictly downward. Lower layers carry no CAD kernel, UI, country-code, or project-specific pricing dependencies.

```mermaid
flowchart TD
  materia-terrain["materia-terrain (incl. geokit)"]
  bimcore["materia.bim.core (Building + Site)"]
  materia-arch["materia-arch"]
  materia-framing["materia-framing (incl. steelkit)"]
  framingauth["materia.framing.authoring"]
  materia-cabinetry["materia-cabinetry"]
  codespt["materia-codes-pt"]
  materia-building["materia-building"]
  geometry["materia.bim.geometry / materia.framing.geometry / materia.bim.ifc"]
  app["app"]

  materia-terrain --> bimcore
  materia-terrain --> materia-arch
  bimcore --> materia-arch
  bimcore --> materia-framing
  bimcore --> materia-cabinetry
  materia-arch --> framingauth
  materia-framing --> framingauth
  materia-arch --> codespt
  bimcore --> codespt
  materia-terrain --> materia-building
  materia-arch --> materia-building
  materia-framing --> materia-building
  framingauth --> materia-building
  materia-cabinetry --> materia-building
  codespt --> materia-building
  bimcore --> geometry
  materia-arch --> geometry
  materia-framing --> geometry
  framingauth --> geometry
  materia-building --> app
  geometry --> app
  materia-cabinetry --> app
  framingauth --> app
```

The workspace `[layering]` policy in [materia.workspace.toml](../materia.workspace.toml) enforces this order alongside `core/` packages (`materia-material`, `materia-drawing`, `materia-component`, `materia-supply`, `materia.project.authoring`, `materia-cad`).

### Package ownership

| Package | Layer role | Owns | Must not depend on |
| --- | --- | --- | --- |
| `materia-terrain` | Site surfaces & geodetic math | Survey frames (`geokit.SurveyFrame`), triangulated terrain, parcel setbacks, polygonal cut/fill earthworks, survey contours | `materia.bim.core`, `materia-cad`, `materia-supply` |
| `materia.bim.core` | Single BIM & Site semantic model | `Building`, `Site`, `SiteReview`, `Storey`, `Space`, `Wall`, `Opening`, `Slab`, `Roof`, `Assembly`, `OrientedBox`, wall network, `QuantitySchedule` | `materia-cad`, `materia-arch`, `materia-framing`, `materia-supply` |
| `materia-arch` | Architectural authoring | HXON binding, spatial topology, constraints and dimension locks, services layout, explicit `FramingExtension` / `FramingDefaults` boundary, `WindowBlueprint` / ADR-006 architectural blueprints (6 components), 2D plan/section/elevation/sheet drawings, schedules, room finishes | `materia-cad`, `materia-framing`, `materia-cabinetry`, `materia-supply`, `codes-pt`, project-specific pricing/takeoff |
| `materia-framing` | Structural framing | Steel section profiles (`steelkit.*`), headless `MemberPose`, stable `PieceIdentity`, `RoofTopology` + `GeneralRoofFraming`, light-gauge steel wall/floor/roof framing, connections, sheathing/board layouts, shop panels, manufacturing audit, bar production plans | `materia-cad`, `materia-arch`, `materia-supply`, `codes-pt` |
| `materia.framing.authoring` | Framing-aware authoring | Interactive steel layout and editing (`SteelLayout`, `SteelFloorLayout`, `SteelRoofLayout`, `SteelSupports`, `SteelEdit`, `SteelTemplates`), panel-attributed `CableRun`, `WorkshopFrame` sheet elevations, `FramingAuthoring` implementation of `materia.arch.FramingExtension`, explicit staged `FramingPipeline` (`Building → Framing → MepRouter`) | `materia-cad`, `materia-supply`, `codes-pt`, `materia-building` |
| `materia-cabinetry` | Millwork & cabinetry | Base cabinet geometry, panel blanks, cut lists, ADR-006 `KitchenCabinetBlueprint` (`cabinetrykit.kitchen-cabinet`) | `materia-cad`, `materia-arch`, `materia-framing`, `materia-supply` |
| `codes-pt` | Jurisdiction compliance | Portuguese building rules (RGEU, RTIEBT, ITED, DL 163/2006, DR 23/95), regional climate/rainfall inputs, permit submission package | `materia-cad`, `materia-framing`, `materia-building`, `materia-supply` |
| `materia-building` | Cross-discipline delivery | Multi-building `Site` HXON authoring (`SiteDocument`, `SiteCheck`, `--check-site`), project measures, building/wall-lining/site budgets delegating to `materia.supply.SupplyBudget`, procurement mapping (`materia-supply`), quantity accounting/reconciliation, multi-discipline house check, review package export, CLI workflows | `materia-cad`, UI |
| `materia-bim` / `materia.bim.geometry` | Native BIM geometry | CadKit-backed BIM projection runtime, live model updates, IFC4 export | `materia-building`, `codes-pt` |
| `materia.framing.geometry` | Native framing geometry | CadKit solids for machined steel members and profiles, two-phase exact `SolidClashReview` | `materia-building`, `codes-pt` |
| `materia.bim.ifc` | IFC export CLI | Composes `materia-arch`, `materia.framing.authoring`, `materia.bim.geometry`, and `materia.framing.geometry` to export buildings with decomposed framing to IFC4 | `materia-building`, `materia-supply` |

### Resolved seam: `materia-arch` and `materia-framing` are independent peers

`materia-arch`, `materia-framing`, and `materia-cabinetry` sit as peers at the same workspace layer over `materia.bim.core`, with zero dependency in either direction between `materia-arch` and `materia-framing`:

- `materia-arch` exposes the explicit `FramingExtension` / `FramingDefaults` boundary (carried on `Plan.framing` or passed explicitly to validation/layout/sheet entrypoints — with zero process-wide global hooks or `__init__` registration) for optional structural framing validation, framing clash geometry, MEP intent routing, and workshop service-frame viewports.
- `materia.framing.authoring` sits one layer above both `materia-arch` and `materia-framing` (and below `codes-pt`, `materia-building`, `materia.bim.ifc`, and `app`), owning interactive steel layout/editing (`SteelLayout`, `SteelFloorLayout`, `SteelRoofLayout`, `SteelSupports`, `SteelEdit`, `SteelTemplates`), `CableRun`, `WorkshopFrame`, `FramingAuthoring.extension()`, and explicit staged `FramingPipeline` (`Building → Framing → MepRouter`).
- `materia-cabinetry` remains an independent peer kit alongside `materia-arch` and `materia-framing`, owning millwork geometry/cut lists and `KitchenCabinetBlueprint` (`cabinetrykit.kitchen-cabinet`), composed alongside `AecComponentRegistry` in `materia-building` (`KitLockfile.defaultRegistry()`).
- `materia.bim.core.OrientedBox` provides shared pure-data oriented bounding box math without coupling `materia-arch` to `materia-framing`.

Do not add `materia-framing` imports to `materia-arch` or `materia-arch` imports to `materia-framing`. Framing-aware plan edits and inspections belong in `materia.framing.authoring` (or `materia-building` for cross-discipline packaging).

## Architectural invariants

### 1. `materia-arch` owns architectural authoring and drawings only

`materia-arch` owns HXON source binding, spatial topology, wall/room/opening editing, clear-dimension constraints, services layout, and 2D drawing sheets. It must not import `materia-supply`, embed project-specific rate catalogues, compute project budgets, or assemble multi-discipline delivery packages. Those responsibilities live in `materia-building`.

### 2. `materia.bim.core.Building` is the single BIM semantic model

All headless AEC packages consume or produce `materia.bim.core.Building`. Domain analyses (`materia-framing`, `materia-cabinetry`, `codes-pt`, `materia-building`) and native geometry adapters (`materia.bim.geometry`, `materia.framing.geometry`, `materia.bim.ifc`) read from this one snapshot so quantities, drawings, structural framing, code checks, and 3D solids cannot drift apart.

### 3. ADR-006 `Blueprint` + struct-derived schemas for reusable components

Reusable architectural components—openings (doors, windows, shading), plumbing and electrical fixtures, cabinets, pre-plumbed service frames, and HVAC/MEP equipment—follow [ADR 006](../core/component/ADR-006-component-model.md) (live on `main` via `materia-component`, `BlueprintCompiler`, `ComponentAssembly`, `ComponentLockfile`, and `arch/src/WindowBlueprint.hx`):

- One component model backed by Haxeon structs (`StructDescriptor`) whose fields are the single source of truth for exported HXON schemas.
- Components evaluate to plain-data `Blueprint` records (inputs, body, ports, facets, findings) with no CAD kernel handles, so headless inspection, schedules, BOM accounting, and code checks run without native geometry.
- Host context (such as wall thickness or structural opening bounds) is passed as explicit `HostInputSpec` inputs rather than mutating the reusable definition.
- Prefabricated multi-part assemblies (panels, service frames, modular pods) compose as recursive `SubAssembly` blueprints and pin revisions via `ComponentLockfile`.

### 4. `Site` sits above `Building`

Multi-building plots are modelled with `Site` above `Building`. `Site` owns plot boundaries, survey controls, terrain (`materia-terrain`), shared civil/drainage/earthworks, and one or more positioned `Building` instances. Individual buildings remain self-contained in local building coordinates so single-building authoring, framing, and code checks stay independent of plot placement.

### 5. Quantity accounting invariant (`audit/quantities`)

Within a single model revision and a single chosen option, every physical item and costed requirement follows the accounting and budget contract in [SupplyAccounting](../core/supply/src/SupplyAccounting.hx), [SupplyBudget](../core/supply/src/SupplyBudget.hx), and [HousingAccounting](building/src/HousingAccounting.hx):

- **Single supply status per physical item:** every item has exactly one `SupplyStatus`—`Supplied(line)`, `Included(owner)`, `NotSupplied`, or `Unresolved`. Duplicate physical paths are rejected, every `Included(owner)` must resolve to an existing supplied line or item, and `Unresolved` items are reported explicitly rather than silently dropped.
- **Explicit basis and unit on every quantity:** every `MeasuredQuantity` states a non-empty `unit` and a `QuantityBasis` (`Net`, `Ordered`, or `Lot`). Totals never mix units or bases.
- **No double-counting waste or stock loss:** a percentage stock-loss allowance (such as `PT04`) may apply only to a `Net` quantity. Combining a loss allowance with an `Ordered` quantity (such as a bar-cutting `ProductionPlan` or ordered roof panels) is rejected.
- **One option at a time:** mutually exclusive alternatives (such as self-assembled vs hired frame assembly, or competing board cutting layouts) are accounted one option at a time; unselected options are marked `NotSupplied` and never summed with the active option.
