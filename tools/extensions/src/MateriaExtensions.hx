package materia.extensions;

import archkit.BuildingExtension;
import archkit.FramingExtension;
import archkit.Plan;
import buildingkit.KitLockfile;
import buildingkit.commands.AecCommandHandler;
import buildingkit.commands.AecCommandService.aecCommands;
import cadkit.parametric.PartHxonExtension;
import cadkit.sheetmetal.SheetHxon;
import cadkit.sheetmetal.commands.SheetCommandHandler;
import cadkit.sheetmetal.commands.SheetCommandService.sheetCommands;
import componentkit.ComponentRegistry;
import componentkit.commands.ExtensionCatalog;
import componentkit.commands.ExtensionCatalog.ExtensionCommandDomain;
import componentkit.commands.ExtensionCatalog.ExtensionSessionAccess;
import componentkit.commands.ExtensionCatalog.MateriaExtension;
import componentkit.extensions.ExtensionCapability;
import framingkit.authoring.FramingAuthoring;
import machinekit.blueprints.MachineKitBlueprints;
import simkit.blueprint.BlueprintMjcfExport.SimkitMjcfExportCapability;
import std.document.ImportResolver;

/** Capability wrapper carrying `archkit.BuildingExtension`s without coupling `core/componentkit/commands` to `archkit`. */
class BuildingExtensionCapability implements ExtensionCapability {

  public function new(public final extensions:Array<BuildingExtension>) {}
}

/**
 * Built-in Materia domain extension bundle composed above the domain kits so
 * `core/componentkit/commands` remains free of concrete domain dependencies.
 */
class MateriaExtensions {
  /** Register all built-in Materia extensions into `catalog` (idempotent). */
  public static function install(?catalog:ExtensionCatalog):ExtensionCatalog {
    final target = catalog ?? ExtensionCatalog.builtin();
    target.register(SheetMetalExtension());
    target.register(FramingExtensionPlugin());
    target.register(AecDeliveryExtension());
    target.register(MechanicalBlueprintsExtension());
    target.register(SimkitBlueprintExtension());
    return target;
  }

  /** Shared process-wide `ExtensionCatalog` with all built-in Materia extensions installed. */
  public static function builtin():ExtensionCatalog return install(ExtensionCatalog.builtin());

  /** Fresh `ExtensionCatalog` populated with all built-in Materia extensions. */
  public static function createBuiltin():ExtensionCatalog return install(ExtensionCatalog());

  /** All registered `archkit.BuildingExtension`s across `catalog` (defaulting to `builtin()`). */
  public static function buildingExtensions(?catalog:ExtensionCatalog):Array<BuildingExtension> {
    final source = catalog ?? builtin();
    final out:Array<BuildingExtension> = [];
    for (cap in source.capabilities()) {
      if (cap is BuildingExtensionCapability) {
        for (ext in cap.extensions) out.push(ext);
      }
    }
    return out;
  }

  /** First registered `FramingExtension` in `catalog` (defaulting to `builtin()`), if any. */
  public static function framingExtension(?catalog:ExtensionCatalog):Null<FramingExtension> {
    for (ext in buildingExtensions(catalog)) {
      if (ext is FramingExtension) return ext;
    }
    return null;
  }

  /** Load an architectural `.hxon` plan with all registered `BuildingExtension`s active. */
  public static function loadPlan(source:String, ?catalog:ExtensionCatalog):Result<Plan, String>
    return Plan.load(source, framingExtension(catalog), buildingExtensions(catalog));

  /** Load an architectural `.hxon` plan with relative imports and all registered `BuildingExtension`s active. */
  public static function loadPlanWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = "", ?catalog:ExtensionCatalog):Result<Plan, String>
    return Plan.loadWithImports(source, resolveImport, sourcePath, framingExtension(catalog),
      buildingExtensions(catalog));
}

private class SheetMetalExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "cadkit.sheetmetal";

  public function partExtensions():Array<PartHxonExtension> return SheetHxon.extensions();

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [
    {
      name: "cad",
      build: () -> sheetCommands(SheetCommandHandler(access.currentPartHxon))
    }
  ];
}

private class FramingExtensionPlugin implements MateriaExtension {
  public function new() {}

  public function id():String return "framingkit.authoring";

  public function capabilities():Array<ExtensionCapability> return [
    BuildingExtensionCapability(FramingAuthoring.extensions())
  ];
}

private class AecDeliveryExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "buildingkit.commands";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String>
    return KitLockfile.registerDefaultBlueprints(registry);

  public function commandDomains():Array<ExtensionCommandDomain> return [
    {
      name: "aec",
      build: () -> aecCommands(AecCommandHandler())
    }
  ];
}

private class MechanicalBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "machinekit.blueprints";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    return Ok();
  }
}

private class SimkitBlueprintExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "simkit.blueprint";

  public function capabilities():Array<ExtensionCapability> return [SimkitMjcfExportCapability()];
}
