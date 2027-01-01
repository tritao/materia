# Runtime `.hx` Extensions

Materia supports third-party runtime `.hx` extensions on both the **desktop editor** (`app-extensions`) and the **headless MCP server** (`materia-extensions-runtime`), built on Haxeon's shared `haxeon-plugin-core`, `haxeon-plugin-host`, and `haxeon-plugins` packages.

Built-in workbenches stay statically compiled for frame-rate and WebAssembly performance, while runtime `.hx` extensions plug into the exact same `EditorPluginBundle` and `ExtensionCatalog` boundaries.

## Manifest Format (`plugin.toml` or `haxeon.toml [plugin]`)

Place a `plugin.toml` beside your `.hx` source file(s):

```toml
id = "example.scene-inspector"
version = "0.1.0"
apiVersion = 1
displayName = "Scene Inspector"
source = "SceneInspectorExtension.hx"
targets = ["editor"] # "editor", "headless", or omit for both
dependsOn = []       # optional IDs of extensions that must load first
capabilities = ["scene.read", "scene.write", "commands.execute"] # optional least-privilege RPC capabilities

[workbench]
id = "example-scene-inspector"
title = "Scene Inspector"
domain = "all"

[[commands]]
id = "example.inspector.select-next"
label = "Inspector: Select Next Object"
handler = "selectNextObject"

[[panels]]
id = "example-scene-inspector-panel"
title = "Scene Inspector"
handler = "renderPanel"
region = "right"
menuOrder = 95
```

You can also embed the same fields under a `[plugin]` table inside a standard `haxeon.toml`, or pass a standalone `.hx` file directly. For desktop extensions, `plugin.toml` (or `haxeon.toml [plugin]`) is the single source of truth for metadata and declarations (`id`, `version`, `displayName`, `dependsOn`, `capabilities`, `[workbench]`, `[[commands]]`, `[[panels]]`, `contributeTo`) — inspectable before compiling any `.hx` code, with no runtime `.hx` override exports.

## Desktop Editor Extensions (User Folder & `--extensions=PATH`)

Interactive desktop launches automatically discover editor-compatible extensions from your user extensions directory (beside `Materia/workspace.json`):
- **Linux:** `$XDG_CONFIG_HOME/Materia/extensions` (or `~/.config/Materia/extensions`)
- **macOS:** `~/Library/Application Support/Materia/extensions`
- **Windows:** `%APPDATA%\Materia\extensions`
- Override the directory with `MATERIA_EXTENSIONS_DIR=/path/to/extensions`, or pass `--no-user-extensions` to skip auto-discovery.

Broken user extensions are isolated into diagnostics rather than blocking startup, and are visible in the built-in **Extensions** dock panel alongside per-extension enable/disable toggles (persisted in `settings.json`) and commands:
- `extensions.reload-all` — synchronously reload all enabled extensions
- `extensions.rescan` — discover and load newly added extensions from the user folder without restarting
- `extensions.open-folder` — create (if needed) and open the user extensions folder
- `extensions.toggle-auto-reload` — toggle automatic frame-loop hot-reloading
- `extensions.show-diagnostics` — print startup and compile/reload diagnostics

You can also pass one or more comma-separated files or directories explicitly (dependencies across directories are resolved globally before compilation):

```sh
materia --extensions=app/examples/extensions
```

Because `app/examples/extensions` contains both `scene-inspector` (`targets = ["editor"]`) and `part-summary` (`targets = ["headless"]`), the desktop loader automatically loads only editor-compatible extensions in topological `dependsOn` order.

Desktop extensions receive the generated `materia.EditorHost` virtual SDK surface (plus `haxeon.ui` widgets):
- `import materia.EditorHost;` — typed, per-instance token-isolated RPCs onto the active `WorkbenchHost`, undoable `SceneEditSurface`, and host-registered domain services (`HostServices.DOMAIN_SERVICES`). Capabilities are **fail-closed by default** (least privilege): omitting `capabilities` or setting `capabilities = []` permits only benign logging/status/discovery RPCs, while privileged RPCs require explicit entries in `manifest.capabilities`:
  - `scene.read`: `listSceneObjects()`, `sceneObject(id)` (returning typed `materia.EditorHost.EditorSceneObjectSummary` records), `sceneObjectCount()`, `selectedObjectId()`, `objectMetadata(id, key)`
  - `scene.write`: `selectObject(id)`, `highlightObjects(ids)`, `clearHighlights()`, undo-safe scene mutations routed through `WorkbenchHost.runSceneEdit(...)` (`createObject(kind, label, x, y, z)`, `duplicateObject(id)`, `renameObject(id, label)`, `setObjectTransform(id, x, y, z)`, `setObjectDimensions(id, width, height, depth)`, `setObjectVisibility(id, visible)`, `setObjectColor(id, red, green, blue)`, `setObjectMetadata(id, key, value)`, `deleteObject(id)`), plus atomic staged undo batches (`beginSceneEditBatch(label)`, `commitSceneEditBatch()`, `cancelSceneEditBatch()`, auto-rolled back on error)
  - `scene.overlay`: declarative 3D viewport overlays (`setViewportOverlays(primitives)`, `clearViewportOverlays()`) using typed `EditorOverlayPrimitive` enum variants (`Line(start, end, label, color, thickness)`, `Box(center, size, label, color, thickness)`, `Point(position, radius, label, color)`, and `Label(position, text, color)` — exposed in guest code as `materia.EditorHost.EditorOverlayPrimitive` with `EditorOverlayVec3` (`{x, y, z}`) vectors and optional `EditorOverlayColor` (`{red, green, blue, alpha}`) colors, defaulting to cyan `(0.2, 0.72, 1.0, 1.0)`, thickness `2.0`, and point radius `4.0`) projected through `PerspectiveCamera` and automatically cleared when the extension is disabled or disposed
  - `scene.pick`: interactive modal 3D viewport point picking backed by `ModalPointPickTool` (`beginPointPick(prompt, onPickHandler, ?onCancelHandler, ?continuous)`, `cancelPointPick()`, `isPointPickActive()`, `lastPickedPoint()` returning typed `Null<materia.EditorHost.EditorPickedPoint>` with `{objectId, x, y, z}`). Single-shot picks (`continuous = false`) complete cleanly without firing `onCancelHandler`; continuous picks (`continuous = true`) stay active until `Escape`, `cancelPointPick()`, a competing viewport tool, or extension disable/dispose.
  - `commands.execute`: `executeCommand(commandId)`
  - `clipboard.write`: `copyToClipboard(text)`
  - `<domain>.service` (resolved automatically for any dotted `<domain>.*` method such as `cad.*`, `aec.*`, `arch.*`, `project.*`, `simulation.*`): calling built-in domain RPC services via `EditorHost.callService(method, argsJson)` or typed generated `materia.domains.*` SDK modules (for example `import materia.domains.Cad;` when domain services are supplied to the loader or live-rescanned from `HostServices.DOMAIN_SERVICES`; `cad.*` is bridged live to the active desktop `.part.hxon` tab including part extensions when `path`/`source` is omitted; other unmapped mutating services require `write`, or `*` for all)
  - Always allowed: `documentLabel()`, `isDocumentBlocked()`, `availableDomainServices()`, `log(message)`, `reportFailure(message)`, `clearFailure()`, `invalidateView()`, `extensionId()`
- Dual-target extensions (`targets = ["editor", "headless"]` or omitted) can `import materia.Host;` — a shared virtual SDK injected on **both** desktop and headless hosts providing `Host.extensionId()`, `Host.log(message)`, and `Host.callService(method, argsJson)` under the same fail-closed capability policy.
- Panels use only standard `haxeon.ui.*` widgets (`Column`, `Row`, `ScrollView`/`ScrollAxis`, `Tabs`/`TabItem`/`TabsSelectionMode`, `Text`, `TextField`, `Button`, `Toggle`, `Slider`, `Select`/`SelectOption`, `ProgressBar`/`ProgressMode`, `StatusBadge`/`StatusTone`, `Divider`, `Spacer`, `Keyed`, `LayoutStyle`, `Insets`, `LayoutAxis`) serialized via `haxeon.ui.PluginUi.render(view, scope)`, decoded by `PluginUiSchema`, and hydrated into real host `haxeon.ui` widgets by `PluginUiHydrator` with plugin-local `onClick`/`onChange` callbacks (no dangling closures across hot reload or unload). Plain-text panel returns (such as from dual-target extensions without `haxeon.ui`) render as `Text`, and panels whose root is already a `ScrollView` are not double-wrapped by the dock container.

Declared `[[commands]]` and `[[panels]]` handlers are verified at load time so missing exports fail immediately with a clear diagnostic.

### Live Hot-Reload

Editing a loaded `.hx` desktop extension on disk automatically triggers a debounced background recompile during editor frame updates:
- **Compatible body edits** live-patch in place without losing state.
- **Structural edits** (new static fields, helper types) reload statefully (`stateVersion` / `saveState` / `restoreState`) under the `plugin.toml`-declared commands and dock panels, validating declared handlers and refreshing open panels.

See [app/examples/extensions/scene-inspector/SceneInspectorExtension.hx](../examples/extensions/scene-inspector/SceneInspectorExtension.hx) for scene inspection/filtering and [app/examples/extensions/array-builder/ArrayBuilderExtension.hx](../examples/extensions/array-builder/ArrayBuilderExtension.hx) for atomic batched authoring, declarative 3D viewport footprint previews, and tabbed `haxeon.ui` panels.

### Author CLI (`materia-mcp extension new|list|validate|dir`)

Scaffold, inspect, and validate runtime `.hx` extensions straight from the command line:

```sh
materia-mcp extension new acme.bolt-checker --target=editor
materia-mcp extension new acme.part-audit --target=headless
materia-mcp extension new acme.shared-tool --target=both --name="Shared Tool"
materia-mcp extension dir
materia-mcp extension list [--dir=<path>]
materia-mcp extension validate [<path>] [--target=all|headless|editor]
```

Pass `--dir=<path>` to scaffold or list a custom folder, or `--force` to overwrite existing files. `extension validate` checks manifest parsing, `apiVersion`, targets, dependency cycles/external deps, capability names, TOML command/panel/workbench declarations, and compiles/verifies handlers for both `"headless"` and `"editor"` extensions (including `materia.EditorHost`, `materia.Host`, `haxeon.ui`, and built-in `materia.domains.*`), exiting non-zero with a structured JSON report when any check fails.

### Typed Domain SDK Modules (`materia.domains.*`)

Built-in domain `ServiceMethodInfo` schemas are wired automatically into both desktop launches (`EditorPluginBundle.withDomainServiceSchemas(...)` -> `SourceEditorExtensionManager`, providing `materia.domains.Cad` and `materia.domains.Aec` out of the box) and headless MCP / `extension validate` launches (`McpSession.builtinDomainMethods()`, providing `materia.domains.Cad`, `materia.domains.Aec`, `materia.domains.Project`, `materia.domains.Blueprint`, `materia.domains.Arch`, `materia.domains.Cam`, `materia.domains.Cnc`, `materia.domains.Stock`, and `materia.domains.Simulation`), and Haxeon's `PluginSdkGenerator.generateDomainModules` generates one typed virtual module per dotted domain prefix under `materia.domains.*`:

```haxe
import materia.domains.Cad;

function checkPart():String {
  // Requires capabilities = ["cad.service"] in plugin.toml
  return Cad.ping("bracket");
}
```

## Headless MCP Extensions (User Folder & `--extensions=PATH`)

Headless `materia-mcp` launches automatically discover `"headless"`-compatible extensions from the same shared user extensions directory (`<configDir>/Materia/extensions`, or `MATERIA_EXTENSIONS_DIR` if set). Pass `--no-user-extensions` to skip auto-discovery.

Broken user extensions are isolated and reported as non-fatal warnings on `stderr` (keeping `stdout` clean for MCP JSON-RPC) without blocking startup, and any extensions that depend on a failed extension are skipped cleanly.

You can also pass one or more comma-separated files or directories explicitly (explicit `--extensions=PATH` errors fail fast):

```sh
materia-mcp --extensions=app/examples/extensions
```

The [Part Summary manifest](../examples/extensions/part-summary/plugin.toml) declares the command and its access to the active part.

```toml
id = "example.part-summary"
version = "0.1.0"
apiVersion = 1
displayName = "Part Summary (Example)"
source = "PartSummaryExtension.hx"
targets = ["headless"]
capabilities = ["part.read"]
commandDomain = "example"

[[commands]]
name = "example.part_summary"
doc = "Summarizes the active .part.hxon source text"
readOnly = true
handler = "summarizePart"
```

Each `[[commands]]` table needs a `name`. The `handler` defaults to that name, `doc` to an empty string, and `readOnly` to `false`. For headless extensions, `plugin.toml` (or `haxeon.toml [plugin]`) is the single source of truth for `id`, `version`, `displayName`, `dependsOn`, `commandDomain` (defaulting to `id`), and `[[commands]]`; runtime `.hx` exports for those fields are ignored. The loader checks every handler before registration and reports missing exports by name.

[PartSummaryExtension.hx](../examples/extensions/part-summary/PartSummaryExtension.hx) imports `materia.ExtensionHost` and implements `summarizePart()`. It reads the active source, logs the counts, and returns JSON with the extension ID, lines, and bytes.

### Headless host capabilities

Capability checks are always enforced (fail-closed by default) for both typed host calls and `ExtensionHost.callService(method, argsJson)`. Omitting `capabilities` or setting `capabilities = []` grants no privileged capabilities:

- `extensionId()`, `commandInputJson()`, and `log(message)` are always available.
- `currentPartSource()` requires `part.read`.
- Any attached MCP method with a `<domain>.<action>` prefix (e.g. `cad.*`, `aec.*`, `arch.*`, `blueprint.*`, `cam.*`, `cnc.*`, `project.*`, `simulation.*`) automatically requires `<domain>.service` even for read-only calls.
- Other attached methods require `write` unless marked `@:readOnly`. The wildcard `*` grants all capabilities.

Both user-directory loaders skip extensions with missing dependencies and report the affected IDs. Unrelated extensions still load.
