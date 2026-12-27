package materia.extensions;

import archkit.AecComponentRegistry;
import archkit.BuildingExtension;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.parametric.PartHxonExtension;
import cadkit.sheetmetal.SheetCommandHandler;
import cadkit.sheetmetal.SheetCommandService.sheetCommands;
import cadkit.sheetmetal.SheetHxon;
import componentkit.ComponentRegistry;
import componentkit.commands.ExtensionCatalog;
import componentkit.commands.ExtensionCatalog.ExtensionCommandDomain;
import componentkit.commands.ExtensionCatalog.ExtensionSessionAccess;
import componentkit.commands.ExtensionCatalog.MateriaExtension;
import deliverykit.commands.AecCommandHandler;
import deliverykit.commands.AecCommandService.aecCommands;
import framingkit.authoring.FramingAuthoring;
import machinekit.blueprints.MachineKitBlueprints;

/**
 * Built-in Materia domain extension bundle composed above the domain kits so
 * `core/componentkit/commands` remains free of concrete domain dependencies.
 */
class MateriaExtensions {
  /** Register all built-in Materia extensions into `catalog` (idempotent). */
  public static function install(?catalog:ExtensionCatalog):ExtensionCatalog {
    final target = catalog ?? ExtensionCatalog.builtin();
    target.register(new SheetMetalExtension());
    target.register(new FramingExtensionPlugin());
    target.register(new AecDeliveryExtension());
    target.register(new MechanicalBlueprintsExtension());
    target.register(new AecBlueprintsExtension());
    target.register(new CabinetryBlueprintsExtension());
    return target;
  }

  /** Shared process-wide `ExtensionCatalog` with all built-in Materia extensions installed. */
  public static function builtin():ExtensionCatalog return install(ExtensionCatalog.builtin());

  /** Fresh `ExtensionCatalog` populated with all built-in Materia extensions. */
  public static function createBuiltin():ExtensionCatalog return install(new ExtensionCatalog());
}

private class SheetMetalExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "cadkit.sheetmetal";

  public function partExtensions():Array<PartHxonExtension> return SheetHxon.extensions();

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [
    {
      name: "cad",
      build: () -> sheetCommands(new SheetCommandHandler(access.currentPartHxon))
    }
  ];
}

private class FramingExtensionPlugin implements MateriaExtension {
  public function new() {}

  public function id():String return "framingkit.authoring";

  public function buildingExtensions():Array<BuildingExtension> return FramingAuthoring.extensions();
}

private class AecDeliveryExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "deliverykit.commands";

  public function commandDomains():Array<ExtensionCommandDomain> return [
    {
      name: "aec",
      build: () -> aecCommands(new AecCommandHandler())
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
