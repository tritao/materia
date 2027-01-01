package materia.arch;

import materia.component.extensions.ExtensionCapability;
import std.document.ImportResolver;

/** The `BuildingExtension`s an extension contributes, and plan loading with all those of a set of capabilities. */
class BuildingExtensionCapability implements ExtensionCapability {

  public function new(public final extensions:Array<BuildingExtension>) {}

  /** All `BuildingExtension`s carried by `capabilities`. */
  public static function extensionsIn(capabilities:Array<ExtensionCapability>):Array<BuildingExtension> {
    final out:Array<BuildingExtension> = [];
    for (capability in capabilities) {
      final building = capability as? BuildingExtensionCapability;
      if (building != null) {
        for (extension in building.extensions) out.push(extension);
      }
    }
    return out;
  }

  /** First `FramingExtension` carried by `capabilities`, if any. */
  public static function framingIn(capabilities:Array<ExtensionCapability>):Null<FramingExtension> {
    for (extension in extensionsIn(capabilities)) {
      if (extension is FramingExtension) return extension;
    }
    return null;
  }

  /** First `MepExtension` carried by `capabilities`, if any. */
  public static function mepIn(capabilities:Array<ExtensionCapability>):Null<MepExtension> {
    for (extension in extensionsIn(capabilities)) {
      if (extension is MepExtension) return extension;
    }
    return null;
  }

  /** Load an architectural `.hxon` plan with the `BuildingExtension`s of `capabilities` active. */
  public static function loadPlan(source:String, capabilities:Array<ExtensionCapability>):Result<Plan, String>
    return Plan.load(source, framingIn(capabilities), extensionsIn(capabilities));

  /** `loadPlan` with relative imports. */
  public static function loadPlanWithImports(source:String, escaping resolveImport:ImportResolver, sourcePath:String,
      capabilities:Array<ExtensionCapability>):Result<Plan, String>
    return Plan.loadWithImports(source, resolveImport, sourcePath, framingIn(capabilities), extensionsIn(capabilities));
}
