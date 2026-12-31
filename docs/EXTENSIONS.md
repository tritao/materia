# Materia Extension Architecture

Materia separates its core kernels (`core/`) from concrete domain kits (`aec/`, `manufacturing/`, `robotics/`) and editor/CLI hosts (`app/`, `tools/mcp/`) using a two-layer extension architecture. None of the packages under `core/` depend on any AEC, manufacturing, or robotics package.

## 1. Headless Extensions (`MateriaExtension` & `ExtensionCatalog`)

- **Contract (`cad/blueprint/commands/src/ExtensionCatalog.hx`):**
  - `MateriaExtension` lets a domain kit or external plugin contribute:
    - `partExtensions()` (`materia.cad.parametric.PartHxonExtension`) for `.part.hxon` blocks, parameter edits, and material queries.
    - `registerBlueprints(registry)` (`materia.component.ComponentRegistry`) for ADR-006 parametric components.
    - `commandDomains()` and `sessionCommandDomains(access)` for MCP / JSON-RPC command domains.
    - `capabilities()` (`ExtensionCapability`) for strongly typed domain capabilities (e.g. `materia.arch.BuildingExtension`) without coupling the catalog to upper kits.
  - `manifest()` (`materia.component.extensions.ExtensionManifest`) gives the extension's `id`, `version`, `displayName`, and `dependsOn`. By default it holds only the `id()`.
  - `ExtensionCatalog` is immutable. `withExtension(ext)` and `withAll(extensions)` return a new catalog, so hosts and tests never share one by accident.
    - Extensions are kept in dependency order: each comes after those in its `dependsOn`, and otherwise in the order given. An extension whose id is already there is left out.
    - A missing dependency or a cycle throws, naming the extensions involved (`materia.component.extensions.ExtensionOrder`).
    - `ExtensionCatalog.empty()` has no extensions, and `DocumentKindExtension` wraps one document kind. The `.job.hxon` kinds and their post-processors are in `manufacturing/jobs` (`materia-jobs`).
    - A `DocumentKindContribution` that runs a timed process implements `estimateCycleTime`, which the verification gate sums against its budget.
    - It exposes `parsePart`, `registerBlueprints`, `commandDomains`, `sessionCommandDomains`, and `capabilities` over all its extensions. `capabilitiesMatching(cap -> cap as? MyCapability)` returns the capabilities of one type.
- **Built-in extensions:** each domain owns its `MateriaExtension`.

  | Extension | Package | Directory |
  | --- | --- | --- |
  | `SheetMetalExtension` | `materia-cad-blueprint-commands` | `cad/blueprint/commands` |
  | `FramingExtensionPlugin` | `materia-framing-extension` | `aec/framing/extension` |
  | `AecDeliveryExtension` | `materia-building-extension` | `aec/building/extension` |
  | `MechanicalBlueprintsExtension` | `materia-machine-extension` | `manufacturing/machine/extension` |
  | `StandardFastenersExtension`, `SimkitBlueprintExtension` | `materia-sim-blueprint` | `sim/sim/blueprint` |

  - A `MateriaExtension` needs the native CAD kernel. A domain whose libraries also build for Wasm keeps it in a separate `extension` package.
  - `materia.arch.BuildingExtensionCapability` carries `BuildingExtension`s through the catalog. Its `loadPlan`, `loadPlanWithImports`, `extensionsIn` and `framingIn` take `catalog.capabilities()`.
  - `AecDeliveryExtension` delegates AEC + cabinetry blueprint registration to `materia.building.KitLockfile.registerDefaultBlueprints` so there is one source of truth.
- **Built-in list (`tools/extensions/src/MateriaExtensions.hx`, package `materia-extensions`):** `MateriaExtensions.createBuiltin()` composes these with the `materia.jobs` document kinds. It defines no extensions of its own.
  - Only composition roots depend on it. `BuiltinWorkbenches` passes `MateriaExtensions.createBuiltin` to `AssemblyEditorExtension`; without a catalog, the blueprint UI has no domain components or document kinds.
- **MCP & CLI hosts (`tools/mcp/`):**
  - `McpSession` auto-registers both stateless and session-bound command domains from its `ExtensionCatalog` (e.g. `aec` delivery commands from `materia.building.commands.AecCommandHandler`).
  - `MateriaCli` dispatches `check`, `inspect`, `render`, and `export` across pluggable `CliDocumentHandler`s (`CadCliHandlers`, `ProjectCliHandlers`, `AecCliHandlers`, plus custom handlers contributed through `ExtensionCatalog` via `DocumentKindContribution` or `CliHandlerCapability`).

## 2. Editor Extensions (`EditorExtension` & `EditorPluginBundle`)

A UI kit adds itself to the desktop and web editor as one `EditorExtension` (`app/core/src/workbench/EditorExtension.hx`), such as `CadEditorExtension` (`materia-cad-ui`) or `HobberEditorExtension` (`flexspline-hobber-ui`):

```haxe
class HumanEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.human.ui", dependsOn: ["materia.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withRenderContributor(() -> HumanWorkerRenderContributor())
      .withWorkbenchContribution("simulation", () -> WorkbenchContribution(kinds: [HumanWorkerKind()]));
}
```

- `EditorPluginBundle` is the immutable set of everything an editor host is made from. `withExtension` and `withExtensions` compose extensions by the same dependency rules as `ExtensionCatalog`, and `extensions()` lists their manifests.
- `BuiltinWorkbenches.defaultBundle()` (`app/src/workbench/`) composes the built-in extensions. Add your own with `defaultBundle().withExtension(...)` and pass the bundle to the editor host.
- A kit adds a workbench other kits can add to with `withExtensibleWorkbench(id, contributed -> MyWorkbench.create(contributed))`.
- A kit adds to such a workbench with `withWorkbenchContribution(workbenchId, () -> WorkbenchContribution(...))`. The factory runs for each set of workbenches, so editors share no state. Creating the workbenches throws if the target is missing.
- `WorkbenchContribution` has a typed slot for what any workbench can take: commands, object kinds, panels, catalog sources, inspector footer sections, viewport header and HUD layers, and lifecycle hooks. `DeclaredWorkbench` applies these.
- A panel says where it docks with a `PanelDockPlacement`: in `WorkbenchPanel.placement` for a contributed panel, or by panel id in `DeclaredWorkbench`'s `placements` for one of its own. It gives the panel's group and order in the default layout, its order in the Simulate control strip, the panels it opens beside, and its `workspace.show.` command. `EditorWorkspaceLayout` in `app-core` names only the editor's own panels, and builds the layouts and the Panels menu from `WorkbenchRegistry.collectPanelPlacements()`. A panel without a placement stays closed until something opens it.
- Its `capabilities` carry what only domain kits have types for. The kit that owns the workbench declares the capability and reads it with `contributed.capabilitiesMatching(...)`: `CuttingPlanCapability`, `PartInspectorCapability`, and `StepPropertyCapability` in `materia-cad-ui`, and `MachineControlCapability`, `MachineGuardCapability`, and `ProcessReportCapability` in `materia.sim.ui`.

The editor (`app/`) keeps its shell (`Main.hx`, `EditorSessionManager`, `EditorChrome`, `EditorToolbar`, `EditorMenus`, `InspectorPanel`, `ObjectKindRegistry`, `ScenePropertyProvider`, `ViewportOverlays`, `EditorScene`, `EditorPerspectiveViewport`) domain-agnostic. An extension reaches it through these extension points:

1. **Task Workbenches (`app/core/src/workbench/`):**
   - `Workbench` / `DeclaredWorkbench` / `WorkbenchRegistry` own task-scoped commands, dock panels (`panelDescriptors` / `registerPanels`), viewport chrome (`viewportHeader`, `viewportFooter`, `viewportHudLayers`), 2D/3D viewport overlays (`viewportOverlays`), viewport handles (`viewportHandles`), inspector views/sections (`inspectorView`, `inspectorSelectedObjectRows`, `inspectorFooterSections`), workspace change reactions (`onWorkspaceChanged`), simulation `SessionProvider`s, and `ObjectKindProvider`s.
   - Each built-in workbench (`CadWorkbench`, `SketchWorkbench`, `AssemblyWorkbench`, `CncWorkbench`, `SimulationWorkbench`, `BimWorkbench`) lives in its own UI kit.
   - Host services reach a workbench through typed slots of `WorkbenchHost.extensions`, so a plugin workbench gets them the same way as a built-in one:
     - `HostServices` (`app-core`) has the shared shell services: `PANELS`, `PROJECT_BROWSER`, `PLAN_TOOL`, `VIEWPORT`, `INSPECTOR`, and `CATALOG`.
     - A UI kit declares the keys of services that name its own types: `CadHostServices.HOST` (`materia-cad-ui`), `BlueprintHostServices.HOST` (`materia.sim.blueprint.ui`), `SimulationHostServices.HOST` and `.TRANSPORT` (`materia.sim.ui`), and `CncHostServices.HOST` (`materia.machine.ui`).
     - The editor registers all of them once, in `app/src/workbench/EditorHostServices.hx`. Read a slot with `host.extensions.get(KEY)` and handle null: another host may not offer the service.
2. **Document Domains (`app/src/editor/EditorDomain.hx`, `EditorDomainRegistry.hx`):**
   - Document-level modes (`ArchitectureDomain`, `BlueprintDomain`, plus plugins via `EditorDomainRegistry.registerFactory`) own document-specific hierarchy providers, layout sync, Escape/Delete behavior, commands, status-bar labels, tab icons, More-menu export commands, collision integrity overlays, and save permissions.
3. **Scene Object Kinds (`app/src/editor/ObjectKindProvider.hx`, `ObjectKindRegistry.hx`):**
   - `ObjectKindRegistry` contains only the core `"rectangle"` primitive; domain object kinds (`CadObjectKinds`, `ExtrusionObjectKind`, `StockSimulationKind`, `HumanWorkerKind`, and plugin kinds) are contributed by their owning workbenches and supply creation defaults, properties, dimension visibility (`showsDimensions`), and typed Inspector buttons (`commandActions`).
4. **HXON Document Openers (`app/src/project/HxonDocumentOpener.hx`):**
   - `ProjectDocumentSession.openDesign` dispatches parsed `.hxon` roots (`Building`, `Site`, ADR-006 blueprint assembly, or custom plugins registered via `HxonDocumentOpenerRegistry.register`) without a hardcoded central ladder.
