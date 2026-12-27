package componentkit.commands;

import archkit.BuildingExtension;
import archkit.FramingExtension;
import archkit.Plan;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.PartHxonExtension;
import componentkit.ComponentRegistry;
import std.document.ImportResolver;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Named MCP / RPC command domain contributed by a `MateriaExtension`. */
typedef ExtensionCommandDomain = {
  final name:String;
  final build:() -> Array<ServiceMethodInfo>;
}

/** Live document access passed to `MateriaExtension.sessionCommandDomains` when assembling an MCP session. */
typedef ExtensionSessionAccess = {
  final currentPartHxon:() -> Null<DocumentHxon>;
}

/**
 * Headless extension contract implemented by built-in domain kits and future external plugins
 * to register HXON part extensions, building extensions, blueprint descriptors, and MCP command
 * domains in one place.
 */
interface MateriaExtension {
  /** Stable unique identifier for this extension (e.g. `"cadkit.sheetmetal"`, `"framingkit.authoring"`). */
  function id():String;

  /** Parametric `.part.hxon` block extensions contributed by this extension. */
  function partExtensions():Array<PartHxonExtension> return [];

  /** Architectural `archkit.Plan` extensions contributed by this extension. */
  function buildingExtensions():Array<BuildingExtension> return [];

  /** Register blueprint component descriptors contributed by this extension into `registry`. */
  function registerBlueprints(_registry:ComponentRegistry):Result<Void, String> return Ok();

  /** Optional stateless MCP / JSON-RPC command domains contributed by this extension. */
  function commandDomains():Array<ExtensionCommandDomain> return [];

  /** Optional session-bound MCP / JSON-RPC command domains contributed by this extension. */
  function sessionCommandDomains(_access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [];
}

/**
 * Composable registry of headless `MateriaExtension`s shared across the editor, MCP server,
 * CLI, and headless tests.
 */
class ExtensionCatalog {
  final extensions:Array<MateriaExtension> = [];
  final byId = new Map<String, MateriaExtension>();

  static final sharedBuiltin:ExtensionCatalog = new ExtensionCatalog();

  public function new() {}

  /** Shared process-wide catalog populated by the application or CLI composition root. */
  public static function builtin():ExtensionCatalog return sharedBuiltin;

  /** Register `extension` if its `id()` is not already present; returns true when newly added. */
  public function register(extension:MateriaExtension):Bool {
    final key = extension.id();
    if (byId.exists(key)) return false;
    byId.set(key, extension);
    extensions.push(extension);
    return true;
  }

  /** All registered extensions in registration order. */
  public function list():Array<MateriaExtension> return extensions.copy();

  /** All contributed `.part.hxon` extensions across registered plugins. */
  public function partExtensions():Array<PartHxonExtension> {
    final out:Array<PartHxonExtension> = [];
    for (ext in extensions) {
      for (partExt in ext.partExtensions()) out.push(partExt);
    }
    return out;
  }

  /** All contributed `archkit.BuildingExtension`s across registered plugins. */
  public function buildingExtensions():Array<BuildingExtension> {
    final out:Array<BuildingExtension> = [];
    for (ext in extensions) {
      for (bExt in ext.buildingExtensions()) out.push(bExt);
    }
    return out;
  }

  /** First registered `FramingExtension`, if any. */
  public function framingExtension():Null<FramingExtension> {
    for (ext in buildingExtensions()) {
      if (ext is FramingExtension) return ext;
    }
    return null;
  }

  /** All stateless MCP / JSON-RPC command domains across registered plugins. */
  public function commandDomains():Array<ExtensionCommandDomain> {
    final out:Array<ExtensionCommandDomain> = [];
    for (ext in extensions) {
      for (domain in ext.commandDomains()) out.push(domain);
    }
    return out;
  }

  /** All session-bound MCP / JSON-RPC command domains across registered plugins. */
  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> {
    final out:Array<ExtensionCommandDomain> = [];
    for (ext in extensions) {
      for (domain in ext.sessionCommandDomains(access)) out.push(domain);
    }
    return out;
  }

  /** Register all blueprints from every registered extension into `registry`. */
  public function registerBlueprints(registry:ComponentRegistry):Result<Array<String>, String> {
    for (ext in extensions) {
      _ = try ext.registerBlueprints(registry);
    }
    return Ok([for (descriptor in registry.list()) descriptor.id]);
  }

  /** Parse a `.part.hxon` source with all registered `PartHxonExtension`s active. */
  public function parsePart(source:String):Result<DocumentHxon, String>
    return DocumentHxon.parse(source, extensions: partExtensions());

  /** Load an architectural `.hxon` plan with all registered `BuildingExtension`s active. */
  public function loadPlan(source:String):Result<Plan, String>
    return Plan.load(source, framingExtension(), buildingExtensions());

  /** Load an architectural `.hxon` plan with relative imports and all registered `BuildingExtension`s active. */
  public function loadPlanWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = ""):Result<Plan, String>
    return Plan.loadWithImports(source, resolveImport, sourcePath, framingExtension(), buildingExtensions());
}
