package materia.extensions;

import materia.arch.BuildingExtension;
import materia.arch.FramingExtension;
import materia.arch.Plan;
import materia.building.KitLockfile;
import materia.building.commands.AecCommandHandler;
import materia.building.commands.AecCommandService.aecCommands;
import materia.cad.parametric.PartHxonExtension;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sheetmetal.commands.SheetCommandHandler;
import materia.cad.sheetmetal.commands.SheetCommandService.sheetCommands;
import materia.component.ComponentRegistry;
import materia.component.commands.ExtensionCatalog.DocumentKindExtension;
import materia.component.commands.ExtensionCatalog.ExtensionCommandDomain;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import materia.component.commands.ExtensionCatalog.MateriaExtension;
import materia.component.commands.ExtensionCatalog;
import materia.component.commands.StandardFastenerBlueprints.StandardFastenersExtension;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.framing.authoring.FramingAuthoring;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.jobs.JobDocumentCatalog;
import materia.sim.blueprint.BlueprintMjcfExport.SimkitMjcfExportCapability;
import std.document.ImportResolver;

/** Capability wrapper carrying `materia.arch.BuildingExtension`s without coupling `core/component/commands` to `materia.arch`. */
class BuildingExtensionCapability implements ExtensionCapability {

  public function new(public final extensions:Array<BuildingExtension>) {}
}

/**
 * Built-in Materia domain extension bundle composed above the domain kits so
 * `core/component/commands` remains free of concrete domain dependencies.
 */
class MateriaExtensions {
  /** `ExtensionCatalog` of the built-in job document kinds and all built-in Materia extensions. */
  public static function createBuiltin():ExtensionCatalog return ExtensionCatalog.empty()
    .withAll([
      for (entry in JobDocumentCatalog.builtinEntries()) DocumentKindExtension(entry.extensionId, entry.docKind)
    ])
    .withAll([
      SheetMetalExtension(),
      FramingExtensionPlugin(),
      AecDeliveryExtension(),
      MechanicalBlueprintsExtension(),
      StandardFastenersExtension(),
      SimkitBlueprintExtension()
    ]);

  /** All `materia.arch.BuildingExtension`s across `catalog` (defaulting to `createBuiltin()`). */
  public static function buildingExtensions(?catalog:ExtensionCatalog):Array<BuildingExtension> return [
    for (cap in (catalog ?? createBuiltin()).capabilitiesMatching(cap -> cap as? BuildingExtensionCapability))
      for (ext in cap.extensions) ext
  ];

  /** First `FramingExtension` in `catalog` (defaulting to `createBuiltin()`), if any. */
  public static function framingExtension(?catalog:ExtensionCatalog):Null<FramingExtension> {
    for (ext in buildingExtensions(catalog)) {
      if (ext is FramingExtension) return ext;
    }
    return null;
  }

  /** Load an architectural `.hxon` plan with all `BuildingExtension`s active. */
  public static function loadPlan(source:String, ?catalog:ExtensionCatalog):Result<Plan, String>
    return Plan.load(source, framingExtension(catalog), buildingExtensions(catalog));

  /** Load an architectural `.hxon` plan with relative imports and all `BuildingExtension`s active. */
  public static function loadPlanWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = "", ?catalog:ExtensionCatalog):Result<Plan, String>
    return Plan.loadWithImports(source, resolveImport, sourcePath, framingExtension(catalog),
      buildingExtensions(catalog));
}

private class SheetMetalExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.cad.sheetmetal";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Sheet metal");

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

  public function id():String return "materia.framing.authoring";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Structural framing");

  public function capabilities():Array<ExtensionCapability> return [
    BuildingExtensionCapability(FramingAuthoring.extensions())
  ];
}

private class AecDeliveryExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.building.commands";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Building delivery");

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String>
    return KitLockfile.registerDefaultBlueprints(registry);

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [
    {
      name: "aec",
      build: () -> aecCommands(AecCommandHandler(access.renderBackend))
    }
  ];
}

private class MechanicalBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.machine.blueprints";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Machine components");

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    return Ok();
  }
}

private class SimkitBlueprintExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.sim.blueprint";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Simulation export");

  public function capabilities():Array<ExtensionCapability> return [SimkitMjcfExportCapability()];
}
