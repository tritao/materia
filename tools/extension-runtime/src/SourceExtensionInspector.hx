package materia.extensions.runtime;

import haxeon.plugins.ManagedSourcePlugin;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import haxeon.plugins.SourcePlugin.VirtualSource;
import std.Comparison;
import std.Exception;
import std.Int64;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.rpc.ServiceDispatch.ServiceMethodInfo;
import std.toml.Toml;
import std.toml.TomlValue;

/** Summary of one discovered runtime `.hx` extension manifest. */
struct ExtensionListEntry {
  public final id:String;
  public final version:String;
  public final displayName:String;
  public final apiVersion:Int;
  public final targets:Array<String>;
  public final capabilities:Array<String>;
  public final dependsOn:Array<String>;
  public final sourcePath:String;
  public final manifestPath:Null<String>;
  public final workbenchId:Null<String>;
  public final contributeTo:Null<String>;
  public final commandCount:Int;
  public final panelCount:Int;
}

/** Result of listing discovered runtime `.hx` extensions in a directory. */
struct ExtensionListReport {
  public final directory:Null<String>;
  public final extensions:Array<ExtensionListEntry>;
  public final diagnostics:Array<String>;
}

/** Validation report for a single discovered extension package or source file. */
struct ExtensionValidationEntry {
  public final id:String;
  public final path:String;
  public final targets:Array<String>;
  public final ok:Bool;
  public final compiledTargets:Array<String>;
  public final errors:Array<String>;
  public final warnings:Array<String>;
}

/** Aggregate validation report produced by `SourceExtensionInspector.validate(...)`. */
struct ExtensionValidationReport {
  public final ok:Bool;
  public final target:String;
  public final checkedCount:Int;
  public final entries:Array<ExtensionValidationEntry>;
  public final diagnostics:Array<String>;
}

private typedef DiscoveredManifest = {
  final manifest:PluginManifest;
  final manifestPath:Null<String>;
}

private typedef DiscoveryResult = {
  final manifests:Array<DiscoveredManifest>;
  final diagnostics:Array<String>;
}

/**
 * Inspects and validates runtime `.hx` Materia extension directories, `plugin.toml` / `haxeon.toml [plugin]`
 * manifests, and standalone `.hx` source files for author tooling (`materia-mcp extension list` / `validate`).
 */
class SourceExtensionInspector {
  static final CORE_CAPABILITIES:ReadonlyArray<String> = [
    "part.read",
    "scene.read",
    "scene.write",
    "scene.overlay",
    "scene.pick",
    "commands.execute",
    "clipboard.write"
  ];

  /** Discovers all runtime `.hx` extensions in `directory` (or the default per-user extensions directory). */
  public static function list(?directory:Path):ExtensionListReport {
    final targetDir = directory ?? SourceExtensionLoader.defaultUserDirectory();
    if (targetDir == null) return ExtensionListReport(null, [], []);
    final dirStr = targetDir.toString();
    if (Files.metadata(targetDir) is Err(_)) return ExtensionListReport(dirStr, [], []);
    final discovered = discoverFaultIsolated(targetDir);
    final entries:Array<ExtensionListEntry> = [];
    for (item in discovered.manifests) {
      final manifest = item.manifest;
      final workbenchRaw = manifest.hostTable("workbench")?.string("id")?.trim();
      final workbenchId = workbenchRaw != null && !workbenchRaw.isEmpty() ? workbenchRaw : null;
      final contribRaw = manifest.hostString("contributeTo")?.trim();
      final contributeTo = contribRaw != null && !contribRaw.isEmpty() ? contribRaw : null;
      final commands = manifest.hostArray("commands");
      final panels = manifest.hostArray("panels");
      entries.push(ExtensionListEntry(manifest.id, manifest.version, manifest.displayName, manifest.apiVersion,
        manifest.targets.copy(), manifest.capabilities.copy(), manifest.dependsOn.copy(),
        manifest.sources.length > 0 ? manifest.sources[0] : "", item.manifestPath, workbenchId, contributeTo,
        commands == null ? 0 : commands.length, panels == null ? 0 : panels.length));
    }
    return ExtensionListReport(dirStr, entries, discovered.diagnostics);
  }

  /**
   * Validates a single extension directory, manifest file, standalone `.hx` file, or parent directory of extensions.
   * Performs manifest, API-version, target, dependency-graph, capability, TOML declaration, and real compile/handler
   * checks for `"headless"` (and pure non-`EditorHost` `"editor"`) targets.
   */
  public static function validate(path:Path, targetFilter:String = "all", ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):ExtensionValidationReport {
    final normalizedTarget = targetFilter.trim().toLowerCase();
    if (normalizedTarget != "all" && normalizedTarget != "headless" && normalizedTarget != "editor") {
      return ExtensionValidationReport(false, normalizedTarget, 0, [],
        ['Unsupported target "$targetFilter" (expected "all", "headless", or "editor")']);
    }
    if (Files.metadata(path) is Err(err)) {
      return ExtensionValidationReport(false, normalizedTarget, 0, [],
        ['Extension path "$path" is not accessible: ${err.describe()}']);
    }

    final discovered = discoverFaultIsolated(path);
    final diagnostics = discovered.diagnostics.copy();
    final batchIds = Map<String, Int>();
    final allManifests:Array<PluginManifest> = [];
    for (item in discovered.manifests) {
      allManifests.push(item.manifest);
      final count = batchIds.get(item.manifest.id);
      batchIds.set(item.manifest.id, count == null ? 1 : count + 1);
    }

    // Detect dependency cycles among extensions present in this batch without rejecting external host built-ins.
    final cycleDiagnostics = PluginOrder.resolveManifestsPartial(allManifests, id -> !batchIds.exists(id)).diagnostics;
    final cycleErrorsById = Map<String, Array<String>>();
    for (diag in cycleDiagnostics) {
      var attached = false;
      for (manifest in allManifests) {
        if (diag.contains(manifest.id)) {
          var list = cycleErrorsById.get(manifest.id);
          if (list == null) {
            list = [];
            cycleErrorsById.set(manifest.id, list);
          }
          if (!list.contains(diag)) list.push(diag);
          attached = true;
        }
      }
      if (!attached) diagnostics.push(diag);
    }

    final entries:Array<ExtensionValidationEntry> = [];
    var allOk = diagnostics.length == 0;
    for (item in discovered.manifests) {
      final manifest = item.manifest;
      if (normalizedTarget != "all" && !manifest.matchesTarget(normalizedTarget)) continue;
      final entry = validateOne(item, normalizedTarget, batchIds, cycleErrorsById, stdlibPath, domainServices);
      if (!entry.ok) allOk = false;
      entries.push(entry);
    }
    return ExtensionValidationReport(allOk, normalizedTarget, entries.length, entries, diagnostics);
  }

  /** Serializes an `ExtensionListReport` to a structured JSON object. */
  public static function listReportToJson(report:ExtensionListReport):JsonValue {
    return JsonValue.Object(JsonObject.of([
      JsonField("directory", report.directory == null ? JsonValue.Null : JsonValue.Text(report.directory)),
      JsonField("count", JsonValue.Integer(Int64.ofInt(report.extensions.length))),
      JsonField("extensions", JsonValue.List([for (entry in report.extensions) listEntryToJson(entry)])),
      JsonField("diagnostics", stringListJson(report.diagnostics))
    ]));
  }

  /** Serializes an `ExtensionValidationReport` to a structured JSON object. */
  public static function validationReportToJson(report:ExtensionValidationReport):JsonValue {
    return JsonValue.Object(JsonObject.of([
      JsonField("ok", JsonValue.Bool(report.ok)),
      JsonField("target", JsonValue.Text(report.target)),
      JsonField("checkedCount", JsonValue.Integer(Int64.ofInt(report.checkedCount))),
      JsonField("entries", JsonValue.List([for (entry in report.entries) validationEntryToJson(entry)])),
      JsonField("diagnostics", stringListJson(report.diagnostics))
    ]));
  }

  static function validateOne(item:DiscoveredManifest, targetFilter:String, batchIds:Map<String, Int>,
      cycleErrorsById:Map<String, Array<String>>, stdlibPath:Null<String>,
      domainServices:Null<ReadonlyArray<ServiceMethodInfo>>):ExtensionValidationEntry {
    final manifest = item.manifest;
    final errors:Array<String> = [];
    final warnings:Array<String> = [];
    final compiledTargets:Array<String> = [];

    if ((batchIds.get(manifest.id) ?? 0) > 1) {
      errors.push('Duplicate extension id "${manifest.id}" in validated path');
    }
    final cycleErrs = cycleErrorsById.get(manifest.id);
    if (cycleErrs != null) {
      for (err in cycleErrs) errors.push(err);
    }
    if (PluginOrder.checkApiVersion(manifest, SourceExtensionHost.API_VERSION) is Err(err)) {
      errors.push(err);
    }
    for (target in manifest.targets) {
      final normalized = target.trim().toLowerCase();
      if (normalized != "editor" && normalized != "headless") {
        errors.push('Unknown target "$target" (expected "editor" or "headless")');
      }
    }
    for (dep in manifest.dependsOn) {
      if (!batchIds.exists(dep)) {
        warnings.push('Depends on external extension "$dep" (expected to be provided by the host)');
      }
    }
    for (cap in manifest.capabilities) {
      if (!isRecognizedCapability(cap)) {
        warnings.push('Unrecognized capability "$cap" (expected a core capability or "<domain>.service")');
      }
    }

    final combinedSourceParts:Array<String> = [];
    for (src in manifest.sources) {
      switch Files.readText(src) {
        case Ok(content): combinedSourceParts.push(content);
        case Err(err): errors.push('Cannot read source file "$src": ${err.describe()}');
      }
    }
    final combinedSource = combinedSourceParts.join("\n");

    final checkHeadless = (targetFilter == "all" || targetFilter == "headless") && manifest.matchesTarget("headless");
    final checkEditor = (targetFilter == "all" || targetFilter == "editor") && manifest.matchesTarget("editor");
    final editorHandlers = validateTomlDeclarations(manifest, checkHeadless, checkEditor, errors, warnings);

    if (checkHeadless && errors.length == 0) {
      switch SourceExtensionLoader.loadManifest(manifest, stdlibPath, domainServices) {
        case Ok(ext):
          defer ext.dispose();
          compiledTargets.push("headless");
        case Err(err):
          errors.push(err);
      }
    }

    if (checkEditor && errors.length == 0) {
      final referencesEditorHost = combinedSource.contains("materia.EditorHost");
      if (!referencesEditorHost && !compiledTargets.contains("headless")) {
        compileEditorWithoutEditorHost(manifest, editorHandlers, stdlibPath, domainServices, errors, compiledTargets);
      } else {
        for (handler in editorHandlers) {
          if (!sourceDeclaresFunction(combinedSource, handler)) {
            errors.push('Editor extension "${manifest.id}" is missing declared handler export "$handler"');
          }
        }
      }
    }

    final fallbackPath = manifest.sources.length > 0 ? manifest.sources[0] : manifest.directory;
    final entryPath = item.manifestPath ?? fallbackPath;
    return ExtensionValidationEntry(manifest.id, entryPath, manifest.targets.copy(), errors.length == 0,
      compiledTargets, errors, warnings);
  }

  static function validateTomlDeclarations(manifest:PluginManifest, checkHeadless:Bool, checkEditor:Bool,
      errors:Array<String>, warnings:Array<String>):Array<String> {
    final editorHandlers:Array<String> = [];
    final commands = manifest.hostArray("commands");
    if (commands != null) {
      for (entry in commands) {
        if (entry is Table(tbl)) {
          if (checkHeadless) {
            final name = (tbl.string("name") ?? "").trim();
            if (name.isEmpty()) {
              errors.push("Headless [[commands]] entry requires a non-empty \"name\"");
            } else {
              final handler = (tbl.string("handler") ?? name).trim();
              if (handler.isEmpty()) errors.push('Headless command "$name" requires a non-empty "handler"');
            }
          }
          if (checkEditor) {
            final id = (tbl.string("id") ?? tbl.string("name") ?? "").trim();
            if (id.isEmpty()) {
              errors.push("Editor [[commands]] entry requires a non-empty \"id\"");
            } else {
              final handler = (tbl.string("handler") ?? tbl.string("function") ?? id).trim();
              if (handler.isEmpty()) {
                errors.push('Editor command "$id" requires a non-empty "handler"');
              } else if (!editorHandlers.contains(handler)) {
                editorHandlers.push(handler);
              }
            }
          }
        } else {
          errors.push("[[commands]] entries must be TOML tables");
        }
      }
    }

    final panels = manifest.hostArray("panels");
    if (panels != null) {
      for (entry in panels) {
        if (entry is Table(tbl)) {
          final id = (tbl.string("id") ?? "").trim();
          if (id.isEmpty()) {
            errors.push("[[panels]] entry requires a non-empty \"id\"");
          }
          final handler = (tbl.string("handler") ?? tbl.string("function") ?? "renderPanel").trim();
          if (handler.isEmpty()) {
            errors.push('Panel "$id" requires a non-empty "handler"');
          } else if (checkEditor && !editorHandlers.contains(handler)) {
            editorHandlers.push(handler);
          }
          final rawRegion = tbl.string("region");
          if (rawRegion != null) {
            final region = rawRegion.trim().toLowerCase();
            if (!region.isEmpty() && region != "left" && region != "right" && region != "bottom") {
              errors.push('Panel "$id" has invalid region "$rawRegion" (expected "left", "right", or "bottom")');
            }
          }
        } else {
          errors.push("[[panels]] entries must be TOML tables");
        }
      }
    }

    final workbench = manifest.hostTable("workbench");
    if (workbench != null) {
      final rawWbId = workbench.string("id");
      if (rawWbId != null && rawWbId.trim().isEmpty()) {
        errors.push("[workbench] \"id\" cannot be empty");
      }
    }

    final section = manifest.pluginSection();
    final rawContrib = section?.string("contributeTo") ?? manifest.rawTable?.string("contributeTo");
    if (rawContrib != null) {
      if (rawContrib.trim().isEmpty()) {
        errors.push("\"contributeTo\" cannot be empty when specified");
      } else if (workbench != null) {
        warnings.push('Both "contributeTo" and [workbench] are declared; "contributeTo" takes precedence');
      }
    }
    return editorHandlers;
  }

  static function compileEditorWithoutEditorHost(manifest:PluginManifest, handlers:Array<String>,
      stdlibPath:Null<String>, domainServices:Null<ReadonlyArray<ServiceMethodInfo>>, errors:Array<String>,
      compiledTargets:Array<String>):Void {
    final virtualSources:Array<VirtualSource> = [
      {path: SourceExtensionHost.COMMON_SDK_PATH, content: SourceExtensionHost.generateCommonSdkSource()}
    ];
    if (domainServices != null && domainServices.length > 0) {
      for (file in SourceExtensionHost.generateDomainSdkFiles(domainServices)) {
        virtualSources.push(file);
      }
    }
    try {
      final runtime = ManagedSourcePlugin({
        manifest: manifest,
        dispatch: (_, _) -> "null",
        virtualSources: virtualSources,
        stdlibPath: stdlibPath,
        livePatching: false,
        includePluginRpc: true,
        includePluginUi: true
      });
      defer runtime.dispose();
      if (runtime.validateHandlers(handlers) is Err(missingErr)) {
        errors.push(missingErr);
        return;
      }
      compiledTargets.push("editor");
    } catch (error:Exception) {
      errors.push('Failed to compile editor extension "${manifest.id}": ${error.message}');
    }
  }

  static function discoverFaultIsolated(path:Path):DiscoveryResult {
    final manifests:Array<DiscoveredManifest> = [];
    final diagnostics:Array<String> = [];
    final pathStr = path.toString();
    switch Files.metadata(path) {
      case Ok(meta) if (meta.isDirectory()):
        final directManifest = path.join(PluginManifest.MANIFEST_FILE);
        if (isFile(directManifest)) {
          loadManifestInto(directManifest.toString(), manifests, diagnostics);
          return {manifests: manifests, diagnostics: diagnostics};
        }
        final directPkg = path.join(PluginManifest.PACKAGE_FILE);
        if (isFile(directPkg) && hasPluginSection(directPkg)) {
          loadManifestInto(directPkg.toString(), manifests, diagnostics);
          return {manifests: manifests, diagnostics: diagnostics};
        }
        switch Files.list(path) {
          case Ok(entries):
            entries.sort((a, b) -> Comparison.compare(a.name, b.name));
            for (entry in entries) {
              final child = path.join(entry.name);
              if (entry.kind == Directory) {
                final childManifest = child.join(PluginManifest.MANIFEST_FILE);
                if (isFile(childManifest)) {
                  loadManifestInto(childManifest.toString(), manifests, diagnostics);
                } else {
                  final childPkg = child.join(PluginManifest.PACKAGE_FILE);
                  if (isFile(childPkg) && hasPluginSection(childPkg)) {
                    loadManifestInto(childPkg.toString(), manifests, diagnostics);
                  }
                }
              } else if (entry.kind == File && entry.name.endsWith(".hx")) {
                manifests.push({
                  manifest: PluginManifest.fromSourceFile(child.toString(), SourceExtensionHost.API_VERSION),
                  manifestPath: null
                });
              }
            }
          case Err(err):
            diagnostics.push('Cannot list extensions directory "$pathStr": ${err.describe()}');
        }
      case Ok(_):
        if (pathStr.endsWith(".toml")) {
          loadManifestInto(pathStr, manifests, diagnostics);
        } else if (pathStr.endsWith(".hx")) {
          manifests.push({
            manifest: PluginManifest.fromSourceFile(pathStr, SourceExtensionHost.API_VERSION),
            manifestPath: null
          });
        } else {
          diagnostics.push('Unsupported extension path "$pathStr" (expected .hx, plugin.toml, haxeon.toml, or directory)');
        }
      case Err(err):
        diagnostics.push('Extension path "$pathStr" is not accessible: ${err.describe()}');
    }
    return {manifests: manifests, diagnostics: diagnostics};
  }

  static function loadManifestInto(manifestPath:String, manifests:Array<DiscoveredManifest>,
      diagnostics:Array<String>):Void {
    switch PluginManifest.loadTomlFile(manifestPath) {
      case Ok(manifest): manifests.push({manifest: manifest, manifestPath: manifestPath});
      case Err(err): diagnostics.push('$manifestPath: $err');
    }
  }

  static function isFile(path:Path):Bool {
    return switch Files.metadata(path) {
      case Ok(meta): meta.isFile();
      case Err(_): false;
    };
  }

  static function hasPluginSection(path:Path):Bool {
    return switch Files.readText(path) {
      case Ok(text):
        switch Toml.parse(text) {
          case Ok(table): table.table("plugin") != null;
          case Err(_): true;
        };
      case Err(_): false;
    };
  }

  static function isRecognizedCapability(capability:String):Bool {
    final trimmed = capability.trim();
    if (trimmed.isEmpty()) return false;
    if (CORE_CAPABILITIES.contains(trimmed)) return true;
    return trimmed.endsWith(".service") && trimmed.byteLength() > ".service".byteLength();
  }

  static function sourceDeclaresFunction(source:String, name:String):Bool {
    final marker = 'function $name';
    final hit = source.find(marker);
    if (hit == null) return false;
    final after = source.slice(hit, source.endIndex()).removePrefix(marker);
    if (after.isEmpty()) return false;
    return after.startsWith("(") || after.startsWith("<") || after.startsWith(" ") || after.startsWith("\t");
  }

  static function listEntryToJson(entry:ExtensionListEntry):JsonValue {
    return JsonValue.Object(JsonObject.of([
      JsonField("id", JsonValue.Text(entry.id)),
      JsonField("version", JsonValue.Text(entry.version)),
      JsonField("displayName", JsonValue.Text(entry.displayName)),
      JsonField("apiVersion", JsonValue.Integer(Int64.ofInt(entry.apiVersion))),
      JsonField("targets", stringListJson(entry.targets)),
      JsonField("capabilities", stringListJson(entry.capabilities)),
      JsonField("dependsOn", stringListJson(entry.dependsOn)),
      JsonField("sourcePath", JsonValue.Text(entry.sourcePath)),
      JsonField("manifestPath", entry.manifestPath == null ? JsonValue.Null : JsonValue.Text(entry.manifestPath)),
      JsonField("workbenchId", entry.workbenchId == null ? JsonValue.Null : JsonValue.Text(entry.workbenchId)),
      JsonField("contributeTo", entry.contributeTo == null ? JsonValue.Null : JsonValue.Text(entry.contributeTo)),
      JsonField("commandCount", JsonValue.Integer(Int64.ofInt(entry.commandCount))),
      JsonField("panelCount", JsonValue.Integer(Int64.ofInt(entry.panelCount)))
    ]));
  }

  static function validationEntryToJson(entry:ExtensionValidationEntry):JsonValue {
    return JsonValue.Object(JsonObject.of([
      JsonField("id", JsonValue.Text(entry.id)),
      JsonField("path", JsonValue.Text(entry.path)),
      JsonField("targets", stringListJson(entry.targets)),
      JsonField("ok", JsonValue.Bool(entry.ok)),
      JsonField("compiledTargets", stringListJson(entry.compiledTargets)),
      JsonField("errors", stringListJson(entry.errors)),
      JsonField("warnings", stringListJson(entry.warnings))
    ]));
  }

  static function stringListJson(items:ReadonlyArray<String>):JsonValue {
    return JsonValue.List([for (item in items) JsonValue.Text(item)]);
  }
}
