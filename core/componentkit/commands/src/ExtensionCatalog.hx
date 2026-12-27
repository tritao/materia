package componentkit.commands;

import archkit.AecComponentRegistry;
import archkit.BuildingExtension;
import archkit.FramingExtension;
import archkit.Plan;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.PartHxonExtension;
import cadkit.sheetmetal.SheetHxon;
import componentkit.ComponentRegistry;
import framingkit.authoring.FramingAuthoring;
import machinekit.blueprints.MachineKitBlueprints;
import std.document.ImportResolver;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Named MCP / RPC command domain contributed by a `MateriaExtension`. */
typedef ExtensionCommandDomain = {
  final name:String;
  final build:() -> Array<ServiceMethodInfo>;
}

/**
 * Headless extension contract implemented by built-in domain kits and future external plugins
 * to register HXON part extensions, building extensions, blueprint descriptors, and MCP command
 * domains in one place.
 */
interface MateriaExtension {
  /** Stable unique identifier for this extension (e.g. `"cadkit.sheetmetal"`, `"framingkit"`). */
  function id():String;

  /** Parametric `.part.hxon` block extensions contributed by this extension. */
  function partExtensions():Array<PartHxonExtension> return [];

  /** Architectural `archkit.Plan` extensions contributed by this extension. */
  function buildingExtensions():Array<BuildingExtension> return [];

  /** Register blueprint component descriptors contributed by this extension into `registry`. */
  function registerBlueprints(_registry:ComponentRegistry):Result<Void, String> return Ok();

  /** Optional MCP / JSON-RPC command domains contributed by this extension. */
  function commandDomains():Array<ExtensionCommandDomain> return [];
}

/**
 * Composable registry of headless `MateriaExtension`s shared across the editor, MCP server,
 * CLI, and headless tests.
 */
class ExtensionCatalog {
  final extensions:Array<MateriaExtension> = [];
  final byId = new Map<String, MateriaExtension>();

  static final sharedBuiltin:ExtensionCatalog = createBuiltin();

  public function new() {}

  /** Shared default catalog with all built-in Materia domain extensions registered. */
  public static function builtin():ExtensionCatalog return sharedBuiltin;

  /** Create a fresh catalog pre-populated with Materia's built-in domain extensions. */
  public static function createBuiltin():ExtensionCatalog {
    final catalog = new ExtensionCatalog();
    catalog.register(new SheetMetalExtension());
    catalog.register(new FramingExtensionPlugin());
    catalog.register(new MechanicalBlueprintsExtension());
    catalog.register(new AecBlueprintsExtension());
    catalog.register(new CabinetryBlueprintsExtension());
    return catalog;
  }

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

  /** All contributed MCP / JSON-RPC command domains across registered plugins. */
  public function commandDomains():Array<ExtensionCommandDomain> {
    final out:Array<ExtensionCommandDomain> = [];
    for (ext in extensions) {
      for (domain in ext.commandDomains()) out.push(domain);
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

private class SheetMetalExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "cadkit.sheetmetal";

  public function partExtensions():Array<PartHxonExtension> return SheetHxon.extensions();
}

private class FramingExtensionPlugin implements MateriaExtension {
  public function new() {}

  public function id():String return "framingkit.authoring";

  public function buildingExtensions():Array<BuildingExtension> return FramingAuthoring.extensions();
}

private class MechanicalBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "machinekit.blueprints";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    return Ok();
  }
}

private class AecBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "archkit.blueprints";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    return Ok();
  }
}

private class CabinetryBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "cabinetrykit.blueprints";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    final cabinet = KitchenCabinetBlueprint.descriptor();
    if (!registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    return Ok();
  }
}
