# Materia Extension Architecture

Materia separates its core kernels (`core/`) from concrete domain kits (`aec/`, `manufacturing/`, `robotics/`) and editor/CLI hosts (`app/`, `tools/mcp/`) using a two-layer extension architecture. None of the packages under `core/` depend on any AEC, manufacturing, or robotics package.

## 1. Headless Extensions (`MateriaExtension` & `ExtensionCatalog`)

- **Core contract (`core/componentkit/commands/src/ExtensionCatalog.hx`):**
  - `MateriaExtension` lets a domain kit or external plugin contribute:
    - `partExtensions()` (`cadkit.parametric.PartHxonExtension`) for `.part.hxon` blocks, parameter edits, and material queries.
    - `registerBlueprints(registry)` (`componentkit.ComponentRegistry`) for ADR-006 parametric components.
    - `commandDomains()` and `sessionCommandDomains(access)` for MCP / JSON-RPC command domains.
    - `capabilities()` (`ExtensionCapability`) for strongly typed domain capabilities (e.g. `archkit.BuildingExtension`) without coupling `core/` to upper kits.
  - `ExtensionCatalog` aggregates registered extensions and exposes `parsePart`, `registerBlueprints`, `commandDomains`, `sessionCommandDomains`, and `capabilities`.
- **Built-in bundle (`tools/extensions/src/MateriaExtensions.hx`, package `materia-extensions`):**
  - Composes Materia's built-in domain extensions (`SheetMetalExtension`, `FramingExtensionPlugin`, `AecDeliveryExtension`, `MechanicalBlueprintsExtension`) above the domain kits.
  - Provides typed AEC helpers (`buildingExtensions`, `framingExtension`, `loadPlan`, `loadPlanWithImports`) backed by `BuildingExtensionCapability`.
  - Delegates AEC + cabinetry blueprint registration to `buildingkit.KitLockfile.registerDefaultBlueprints` so there is one source of truth.
- **MCP & CLI hosts (`tools/mcp/`):**
  - `McpSession` auto-registers both stateless and session-bound command domains from its `ExtensionCatalog` (e.g. `cad` sheet-metal commands from `cadkit.sheetmetal.commands.SheetCommandHandler` and `aec` delivery commands from `buildingkit.commands.AecCommandHandler`).
  - `MateriaCli` dispatches `check`, `inspect`, `render`, and `export` across pluggable `CliDocumentHandler`s (`CadCliHandlers`, `ProjectCliHandlers`, `AecCliHandlers`, plus custom handlers contributed through `ExtensionCatalog` via `DocumentKindContribution` or `CliHandlerCapability`).

## 2. Editor Extensions (`Workbench`, `EditorDomain`, `ObjectKindProvider`, `HxonDocumentOpener`)

The desktop and web editor (`app/`) keeps its shell (`Main.hx`, `EditorSessionManager`, `EditorChrome`, `EditorToolbar`, `EditorMenus`, `InspectorPanel`, `ObjectKindRegistry`, `ScenePropertyProvider`, `ViewportOverlays`, `EditorScene`, `EditorPerspectiveViewport`) domain-agnostic through four focused extension points:

1. **Task Workbenches (`app/src/workbench/`):**
   - `Workbench` / `DeclaredWorkbench` / `WorkbenchRegistry` own task-scoped commands, dock panels (`panelDescriptors` / `registerPanels`), viewport chrome (`viewportHeader`, `viewportFooter`, `viewportHudLayers`), 2D/3D viewport overlays (`viewportOverlays`), viewport handles (`viewportHandles`), inspector views/sections (`inspectorView`, `inspectorSelectedObjectRows`, `inspectorFooterSections`), workspace change reactions (`onWorkspaceChanged`), simulation `SessionProvider`s, and `ObjectKindProvider`s.
   - Built-in workbenches live in modular files (`CadWorkbench`, `SketchWorkbench`, `AssemblyWorkbench`, `CncWorkbench`, `SimulationWorkbench`) composed by `BuiltinWorkbenches`, which exposes `registerPluginFactory` and `registerArchitecturePluginFactory` for external plugins.
   - Host services reach a workbench through typed slots of `WorkbenchHost.extensions`, so a plugin workbench gets them the same way as a built-in one:
     - `HostServices` (`app-core`) has the shared shell services: `PANELS`, `PROJECT_BROWSER`, `PLAN_TOOL`, `VIEWPORT`, `INSPECTOR`, and `CATALOG`.
     - A UI kit declares the keys of services that name its own types: `CadHostServices.HOST` (`cadkit.ui`), `BlueprintHostServices.HOST` (`simkit.blueprint.ui`), `SimulationHostServices.HOST` and `.TRANSPORT` (`simkit.ui`), `CncHostServices.HOST` (`machinekit.ui`), and `RecipeHostServices.HOST` (`machinekit.recipe.ui`).
     - The editor registers all of them once, in `app/src/workbench/EditorHostServices.hx`. Read a slot with `host.extensions.get(KEY)` and handle null: another host may not offer the service.
     - The `*WorkbenchOptions` of a kit's `create()` hold only what other kits contribute to that workbench, such as extra commands, panels, object kinds, and session providers.
2. **Document Domains (`app/src/editor/EditorDomain.hx`, `EditorDomainRegistry.hx`):**
   - Document-level modes (`ArchitectureDomain`, `BlueprintDomain`, `RecipeDomain`, plus plugins via `EditorDomainRegistry.registerFactory`) own document-specific hierarchy providers, layout sync, Escape/Delete behavior, commands, status-bar labels, tab icons, More-menu export commands, collision integrity overlays, and save permissions.
3. **Scene Object Kinds (`app/src/editor/ObjectKindProvider.hx`, `ObjectKindRegistry.hx`):**
   - `ObjectKindRegistry` contains only the core `"rectangle"` primitive; domain object kinds (`CadObjectKinds`, `ExtrusionObjectKind`, `StockSimulationKind`, `HumanWorkerKind`, and plugin kinds) are contributed by their owning workbenches and supply creation defaults, properties, dimension visibility (`showsDimensions`), and typed Inspector buttons (`commandActions`).
4. **HXON Document Openers (`app/src/project/HxonDocumentOpener.hx`):**
   - `ProjectDocumentSession.openDesign` dispatches parsed `.hxon` roots (`Building`, `Site`, ADR-006 blueprint assembly, mechanical recipe, or custom plugins registered via `HxonDocumentOpenerRegistry.register`) without a hardcoded central ladder.
