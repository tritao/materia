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

You can also embed the same fields under a `[plugin]` table inside a standard `haxeon.toml`, or pass a standalone `.hx` file directly. Static desktop metadata (`[workbench]`, `[[commands]]`, `[[panels]]`, `contributeTo`) declared in `plugin.toml` is inspectable before compiling any `.hx` code, and may optionally be overridden dynamically by `.hx` exports.

## Desktop Editor Extensions (`--extensions=PATH`)

Launch the desktop editor with one or more comma-separated files or directories (dependencies across directories are resolved globally before compilation):

```sh
materia --extensions=app/examples/extensions
```

Because `app/examples/extensions` contains both `scene-inspector` (`targets = ["editor"]`) and `part-summary` (`targets = ["headless"]`), the desktop loader automatically loads only editor-compatible extensions in topological `dependsOn` order.

Desktop extensions receive two generated virtual SDK surfaces:
- `import materia.EditorHost;` — typed, per-instance token-isolated RPCs onto the active `WorkbenchHost` and `SceneSurface` (gated by `manifest.capabilities` when declared: `scene.read`, `scene.write`, `commands.execute`, `clipboard.write`):
  - `listSceneObjects()`, `sceneObject(id)`, `sceneObjectCount()`
  - `selectObject(id)`, `highlightObjects(ids)`, `clearHighlights()`, `selectedObjectId()`
  - `executeCommand(commandId)`, `documentLabel()`, `isDocumentBlocked()`
  - `log(message)`, `reportFailure(message)`, `clearFailure()`, `copyToClipboard(text)`, `invalidateView()`, `extensionId()`
- Standard `haxeon.ui.*` widgets (`Column`, `Row`, `Text`, `Button`, `Toggle`, `Slider`, `Divider`, `Spacer`, `Keyed`, `LayoutStyle`, `Insets`, `LayoutAxis`) serialized via `haxeon.ui.PluginUi.render(view, scope)` and hydrated into real host `haxeon.ui` widgets by `PluginUiHydrator` with plugin-local `onClick`/`onChange` callbacks (no dangling closures across hot reload or unload).

Declared `[[commands]]` and `[[panels]]` handlers are verified at load time so missing exports fail immediately with a clear diagnostic.

### Live Hot-Reload

Editing a loaded `.hx` desktop extension on disk automatically triggers a debounced background recompile during editor frame updates:
- **Compatible body edits** live-patch in place without losing state.
- **Structural edits** (new static fields, added/removed commands or dock panels) reload statefully (`stateVersion` / `saveState` / `restoreState`) and re-register commands and dock panels live in `CommandRegistry` and `DockWorkspaceModel`.

See [app/examples/extensions/scene-inspector/SceneInspectorExtension.hx](../examples/extensions/scene-inspector/SceneInspectorExtension.hx) for a complete runnable desktop example.

## Headless MCP Extensions (`materia-mcp --extensions=PATH`)

Launch the MCP server with the same directory or a specific extension path:

```sh
materia-mcp --extensions=app/examples/extensions
```

Headless extensions import `materia.ExtensionHost`, which exposes:
- `extensionId()`, `commandInputJson()`, `currentPartSource()`, `log(message)`
- `callService(method, argsJson)` to invoke built-in `McpSession` domain services (`cad`, `project`, `arch`, `blueprint`, `cam`, `cnc`, `stock`, `simulation`).

See [app/examples/extensions/part-summary/PartSummaryExtension.hx](../examples/extensions/part-summary/PartSummaryExtension.hx) for a complete runnable headless example.
