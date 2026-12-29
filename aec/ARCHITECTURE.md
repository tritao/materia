# AEC Architecture

This document defines the package boundaries, dependency layers, and invariants for the `aec/` tree.

## Dependency layers

Packages depend strictly downward. Lower layers carry no CAD kernel, UI, country-code, or project-specific pricing dependencies.

```mermaid
flowchart TD
  terrainkit["terrainkit (incl. geokit)"]
  bimcore["bimkit.core (Building + Site)"]
  archkit["archkit"]
  framingkit["framingkit (incl. steelkit)"]
  framingauth["framingkit.authoring"]
  cabinetrykit["cabinetrykit"]
  codespt["codes-pt"]
  buildingkit["buildingkit"]
  geometry["bimkit.geometry / framingkit.geometry / bimkit.ifc"]
  app["app"]

  terrainkit --> bimcore
  terrainkit --> archkit
  bimcore --> archkit
  bimcore --> framingkit
  bimcore --> cabinetrykit
  archkit --> framingauth
  framingkit --> framingauth
  archkit --> codespt
  bimcore --> codespt
  terrainkit --> buildingkit
  archkit --> buildingkit
  framingkit --> buildingkit
  framingauth --> buildingkit
  cabinetrykit --> buildingkit
  codespt --> buildingkit
  bimcore --> geometry
  archkit --> geometry
  framingkit --> geometry
  framingauth --> geometry
  buildingkit --> app
  geometry --> app
  cabinetrykit --> app
  framingauth --> app
```

The workspace `[layering]` policy in [materia.workspace.toml](../materia.workspace.toml) enforces this order alongside `core/` packages (`materialkit`, `drawingkit`, `componentkit`, `supplykit`, `projectkit.authoring`, `materia-cad`).

### Package ownership

| Package | Layer role | Owns | Must not depend on |
| --- | --- | --- | --- |
| `terrainkit` | Site surfaces & geodetic math | Survey frames (`geokit.SurveyFrame`), triangulated terrain, parcel setbacks, polygonal cut/fill earthworks, survey contours | `bimkit.core`, `materia-cad`, `supplykit` |
| `bimkit.core` | Single BIM & Site semantic model | `Building`, `Site`, `SiteReview`, `Storey`, `Space`, `Wall`, `Opening`, `Slab`, `Roof`, `Assembly`, `OrientedBox`, wall network, `QuantitySchedule` | `materia-cad`, `archkit`, `framingkit`, `supplykit` |
| `archkit` | Architectural authoring | HXON binding, spatial topology, constraints and dimension locks, services layout, explicit `FramingExtension` / `FramingDefaults` boundary, `WindowBlueprint` / ADR-006 architectural blueprints (6 components), 2D plan/section/elevation/sheet drawings, schedules, room finishes | `materia-cad`, `framingkit`, `cabinetrykit`, `supplykit`, `codes-pt`, project-specific pricing/takeoff |
| `framingkit` | Structural framing | Steel section profiles (`steelkit.*`), headless `MemberPose`, stable `PieceIdentity`, `RoofTopology` + `GeneralRoofFraming`, light-gauge steel wall/floor/roof framing, connections, sheathing/board layouts, shop panels, manufacturing audit, bar production plans | `materia-cad`, `archkit`, `supplykit`, `codes-pt` |
| `framingkit.authoring` | Framing-aware authoring | Interactive steel layout and editing (`SteelLayout`, `SteelFloorLayout`, `SteelRoofLayout`, `SteelSupports`, `SteelEdit`, `SteelTemplates`), panel-attributed `CableRun`, `WorkshopFrame` sheet elevations, `FramingAuthoring` implementation of `archkit.FramingExtension`, explicit staged `FramingPipeline` (`Building → Framing → MepRouter`) | `materia-cad`, `supplykit`, `codes-pt`, `buildingkit` |
| `cabinetrykit` | Millwork & cabinetry | Base cabinet geometry, panel blanks, cut lists, ADR-006 `KitchenCabinetBlueprint` (`cabinetrykit.kitchen-cabinet`) | `materia-cad`, `archkit`, `framingkit`, `supplykit` |
| `codes-pt` | Jurisdiction compliance | Portuguese building rules (RGEU, RTIEBT, ITED, DL 163/2006, DR 23/95), regional climate/rainfall inputs, permit submission package | `materia-cad`, `framingkit`, `buildingkit`, `supplykit` |
| `buildingkit` | Cross-discipline delivery | Multi-building `Site` HXON authoring (`SiteDocument`, `SiteCheck`, `--check-site`), project measures, building/wall-lining/site budgets delegating to `supplykit.SupplyBudget`, procurement mapping (`supplykit`), quantity accounting/reconciliation, multi-discipline house check, review package export, CLI workflows | `materia-cad`, UI |
| `bimkit` / `bimkit.geometry` | Native BIM geometry | CadKit-backed BIM projection runtime, live model updates, IFC4 export | `buildingkit`, `codes-pt` |
| `framingkit.geometry` | Native framing geometry | CadKit solids for machined steel members and profiles, two-phase exact `SolidClashReview` | `buildingkit`, `codes-pt` |
| `bimkit.ifc` | IFC export CLI | Composes `archkit`, `framingkit.authoring`, `bimkit.geometry`, and `framingkit.geometry` to export buildings with decomposed framing to IFC4 | `buildingkit`, `supplykit` |

### Resolved seam: `archkit` and `framingkit` are independent peers

`archkit`, `framingkit`, and `cabinetrykit` sit as peers at the same workspace layer over `bimkit.core`, with zero dependency in either direction between `archkit` and `framingkit`:

- `archkit` exposes the explicit `FramingExtension` / `FramingDefaults` boundary (carried on `Plan.framing` or passed explicitly to validation/layout/sheet entrypoints — with zero process-wide global hooks or `__init__` registration) for optional structural framing validation, framing clash geometry, MEP intent routing, and workshop service-frame viewports.
- `framingkit.authoring` sits one layer above both `archkit` and `framingkit` (and below `codes-pt`, `buildingkit`, `bimkit.ifc`, and `app`), owning interactive steel layout/editing (`SteelLayout`, `SteelFloorLayout`, `SteelRoofLayout`, `SteelSupports`, `SteelEdit`, `SteelTemplates`), `CableRun`, `WorkshopFrame`, `FramingAuthoring.extension()`, and explicit staged `FramingPipeline` (`Building → Framing → MepRouter`).
- `cabinetrykit` remains an independent peer kit alongside `archkit` and `framingkit`, owning millwork geometry/cut lists and `KitchenCabinetBlueprint` (`cabinetrykit.kitchen-cabinet`), composed alongside `AecComponentRegistry` in `buildingkit` (`KitLockfile.defaultRegistry()`).
- `bimkit.core.OrientedBox` provides shared pure-data oriented bounding box math without coupling `archkit` to `framingkit`.

Do not add `framingkit` imports to `archkit` or `archkit` imports to `framingkit`. Framing-aware plan edits and inspections belong in `framingkit.authoring` (or `buildingkit` for cross-discipline packaging).

## Architectural invariants

### 1. `archkit` owns architectural authoring and drawings only

`archkit` owns HXON source binding, spatial topology, wall/room/opening editing, clear-dimension constraints, services layout, and 2D drawing sheets. It must not import `supplykit`, embed project-specific rate catalogues, compute project budgets, or assemble multi-discipline delivery packages. Those responsibilities live in `buildingkit`.

### 2. `bimkit.core.Building` is the single BIM semantic model

All headless AEC packages consume or produce `bimkit.core.Building`. Domain analyses (`framingkit`, `cabinetrykit`, `codes-pt`, `buildingkit`) and native geometry adapters (`bimkit.geometry`, `framingkit.geometry`, `bimkit.ifc`) read from this one snapshot so quantities, drawings, structural framing, code checks, and 3D solids cannot drift apart.

### 3. ADR-006 `Blueprint` + struct-derived schemas for reusable components

Reusable architectural components—openings (doors, windows, shading), plumbing and electrical fixtures, cabinets, pre-plumbed service frames, and HVAC/MEP equipment—follow [ADR 006](../core/componentkit/ADR-006-component-model.md) (live on `main` via `componentkit`, `BlueprintCompiler`, `ComponentAssembly`, `ComponentLockfile`, and `archkit/src/WindowBlueprint.hx`):

- One component model backed by Haxeon structs (`StructDescriptor`) whose fields are the single source of truth for exported HXON schemas.
- Components evaluate to plain-data `Blueprint` records (inputs, body, ports, facets, findings) with no CAD kernel handles, so headless inspection, schedules, BOM accounting, and code checks run without native geometry.
- Host context (such as wall thickness or structural opening bounds) is passed as explicit `HostInputSpec` inputs rather than mutating the reusable definition.
- Prefabricated multi-part assemblies (panels, service frames, modular pods) compose as recursive `SubAssembly` blueprints and pin revisions via `ComponentLockfile`.

### 4. `Site` sits above `Building`

Multi-building plots are modelled with `Site` above `Building`. `Site` owns plot boundaries, survey controls, terrain (`terrainkit`), shared civil/drainage/earthworks, and one or more positioned `Building` instances. Individual buildings remain self-contained in local building coordinates so single-building authoring, framing, and code checks stay independent of plot placement.

### 5. Quantity accounting invariant (`audit/quantities`)

Within a single model revision and a single chosen option, every physical item and costed requirement follows the accounting and budget contract in [SupplyAccounting](../core/supplykit/src/SupplyAccounting.hx), [SupplyBudget](../core/supplykit/src/SupplyBudget.hx), and [HousingAccounting](buildingkit/src/HousingAccounting.hx):

- **Single supply status per physical item:** every item has exactly one `SupplyStatus`—`Supplied(line)`, `Included(owner)`, `NotSupplied`, or `Unresolved`. Duplicate physical paths are rejected, every `Included(owner)` must resolve to an existing supplied line or item, and `Unresolved` items are reported explicitly rather than silently dropped.
- **Explicit basis and unit on every quantity:** every `MeasuredQuantity` states a non-empty `unit` and a `QuantityBasis` (`Net`, `Ordered`, or `Lot`). Totals never mix units or bases.
- **No double-counting waste or stock loss:** a percentage stock-loss allowance (such as `PT04`) may apply only to a `Net` quantity. Combining a loss allowance with an `Ordered` quantity (such as a bar-cutting `ProductionPlan` or ordered roof panels) is rejected.
- **One option at a time:** mutually exclusive alternatives (such as self-assembled vs hired frame assembly, or competing board cutting layouts) are accounted one option at a time; unselected options are marked `NotSupplied` and never summed with the active option.
