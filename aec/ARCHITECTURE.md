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
  cabinetrykit["cabinetrykit"]
  codespt["codes-pt"]
  deliverykit["deliverykit"]
  geometry["bimkit.geometry / framingkit.geometry / archkit-ifc"]
  app["app"]

  terrainkit --> bimcore
  terrainkit --> archkit
  bimcore --> archkit
  bimcore --> framingkit
  bimcore --> cabinetrykit
  archkit --> codespt
  bimcore --> codespt
  terrainkit --> deliverykit
  archkit --> deliverykit
  framingkit --> deliverykit
  codespt --> deliverykit
  bimcore --> geometry
  archkit --> geometry
  framingkit --> geometry
  deliverykit --> app
  geometry --> app
  cabinetrykit --> app
```

The workspace `[layering]` policy in [materia.workspace.toml](../materia.workspace.toml) enforces this order alongside `core/` packages (`materialkit`, `drawingkit`, `componentkit`, `supplykit`, `projectkit.authoring`, `cadkit`).

### Package ownership

| Package | Layer role | Owns | Must not depend on |
| --- | --- | --- | --- |
| `terrainkit` | Site surfaces & geodetic math | Survey frames (`geokit.SurveyFrame`), triangulated terrain, parcel setbacks, polygonal cut/fill earthworks, survey contours | `bimkit.core`, `cadkit`, `supplykit` |
| `bimkit.core` | Single BIM & Site semantic model | `Building`, `Site`, `SiteReview`, `Storey`, `Space`, `Wall`, `Opening`, `Slab`, `Roof`, `Assembly`, wall network, `QuantitySchedule` | `cadkit`, `archkit`, `framingkit`, `supplykit` |
| `archkit` | Architectural authoring | HXON binding, spatial topology, constraints and dimension locks, services layout, `WindowBlueprint` / ADR-006 architectural blueprints, 2D plan/section/elevation/sheet drawings, schedules, room finishes | `cadkit`, `supplykit`, `codes-pt`, project-specific pricing/takeoff |
| `framingkit` | Structural framing | Steel section profiles (`steelkit.*`), headless `MemberPose`, stable `PieceIdentity`, `RoofTopology` + `GeneralRoofFraming`, light-gauge steel wall/floor/roof framing, connections, sheathing/board layouts, shop panels, manufacturing audit, bar production plans | `cadkit`, `archkit`, `supplykit`, `codes-pt` |
| `cabinetrykit` | Millwork & cabinetry | Base cabinet geometry, panel blanks, cut lists | `cadkit`, `archkit`, `framingkit`, `supplykit` |
| `codes-pt` | Jurisdiction compliance | Portuguese building rules (RGEU, RTIEBT, ITED, DL 163/2006, DR 23/95), regional climate/rainfall inputs, permit submission package | `cadkit`, `deliverykit`, `supplykit` |
| `deliverykit` | Cross-discipline delivery | Multi-building `Site` HXON authoring (`SiteDocument`, `SiteCheck`, `--check-site`), project measures, rate-catalogue pricing, procurement mapping (`supplykit`), quantity accounting/reconciliation, multi-discipline house check, review package export, CLI workflows | `cadkit`, UI |
| `bimkit` / `bimkit.geometry` | Native BIM geometry | CadKit-backed BIM projection runtime, live model updates, IFC4 export | `deliverykit`, `codes-pt` |
| `framingkit.geometry` | Native framing geometry | CadKit solids for machined steel members and profiles, two-phase exact `SolidClashReview` | `deliverykit`, `codes-pt` |
| `archkit-ifc` | IFC export CLI | Composes `archkit`, `bimkit.geometry`, and `framingkit.geometry` to export buildings with decomposed framing to IFC4 | `deliverykit`, `supplykit` |

### Transitional seam: `archkit` -> `framingkit`

Target layering places `archkit`, `framingkit`, and `cabinetrykit` as peers over `bimkit.core`. Today `archkit` has dropped `supplykit` and all project-specific takeoff, pricing, and packaging modules (now in `deliverykit`), while retaining a transitional dependency on `framingkit` for:

- `Plan` / `Construction` / `WallEdit` / `AssemblyEdit` / `CeilingLayout` validating steel presets, anchors, and framing rules during `Plan.resolve`.
- `SteelLayout`, `SteelFloorLayout`, `SteelRoofLayout`, `SteelSupports`, `SteelSystem`, `SteelTemplates`, and `SteelEdit` providing interactive steel layout edits on `Plan`.
- `ServiceReview`, `RoofMoistureReview`, `CableRun`, `WorkshopFrame`, and `Sheets` inspecting framing steel and roof panels (several of which are also consumed by `codes-pt`).

Do not add new `framingkit` imports to `archkit`. Sever this seam by moving framing-specific validation and layout hooks behind an extension boundary or into a framing-aware authoring layer above `archkit` and `framingkit`.

## Architectural invariants

### 1. `archkit` owns architectural authoring and drawings only

`archkit` owns HXON source binding, spatial topology, wall/room/opening editing, clear-dimension constraints, services layout, and 2D drawing sheets. It must not import `supplykit`, embed project-specific rate catalogues, compute project budgets, or assemble multi-discipline delivery packages. Those responsibilities live in `deliverykit`.

### 2. `bimkit.core.Building` is the single BIM semantic model

All headless AEC packages consume or produce `bimkit.core.Building`. Domain analyses (`framingkit`, `cabinetrykit`, `codes-pt`, `deliverykit`) and native geometry adapters (`bimkit.geometry`, `framingkit.geometry`, `archkit-ifc`) read from this one snapshot so quantities, drawings, structural framing, code checks, and 3D solids cannot drift apart.

### 3. ADR-006 `Blueprint` + struct-derived schemas for reusable components

Reusable architectural components—openings (doors, windows, shading), plumbing and electrical fixtures, cabinets, pre-plumbed service frames, and HVAC/MEP equipment—follow [ADR 006](../core/componentkit/ADR-006-component-model.md) (live on `main` via `componentkit`, `BlueprintCompiler`, `ComponentAssembly`, `ComponentLockfile`, and `archkit/src/WindowBlueprint.hx`):

- One component model backed by Haxeon structs (`StructDescriptor`) whose fields are the single source of truth for exported HXON schemas.
- Components evaluate to plain-data `Blueprint` records (inputs, body, ports, facets, findings) with no CAD kernel handles, so headless inspection, schedules, BOM accounting, and code checks run without native geometry.
- Host context (such as wall thickness or structural opening bounds) is passed as explicit `HostInputSpec` inputs rather than mutating the reusable definition.
- Prefabricated multi-part assemblies (panels, service frames, modular pods) compose as recursive `SubAssembly` blueprints and pin revisions via `ComponentLockfile`.

### 4. `Site` sits above `Building`

Multi-building plots are modelled with `Site` above `Building`. `Site` owns plot boundaries, survey controls, terrain (`terrainkit`), shared civil/drainage/earthworks, and one or more positioned `Building` instances. Individual buildings remain self-contained in local building coordinates so single-building authoring, framing, and code checks stay independent of plot placement.

### 5. Quantity accounting invariant (`audit/quantities`)

Within a single model revision and a single chosen option, every physical item and costed requirement follows the accounting contract in [SupplyAccounting](../core/supplykit/src/SupplyAccounting.hx) and [HousingAccounting](deliverykit/src/HousingAccounting.hx):

- **Single supply status per physical item:** every item has exactly one `SupplyStatus`—`Supplied(line)`, `Included(owner)`, `NotSupplied`, or `Unresolved`. Duplicate physical paths are rejected, every `Included(owner)` must resolve to an existing supplied line or item, and `Unresolved` items are reported explicitly rather than silently dropped.
- **Explicit basis and unit on every quantity:** every `MeasuredQuantity` states a non-empty `unit` and a `QuantityBasis` (`Net`, `Ordered`, or `Lot`). Totals never mix units or bases.
- **No double-counting waste or stock loss:** a percentage stock-loss allowance (such as `PT04`) may apply only to a `Net` quantity. Combining a loss allowance with an `Ordered` quantity (such as a bar-cutting `ProductionPlan` or ordered roof panels) is rejected.
- **One option at a time:** mutually exclusive alternatives (such as self-assembled vs hired frame assembly, or competing board cutting layouts) are accounted one option at a time; unselected options are marked `NotSupplied` and never summed with the active option.
