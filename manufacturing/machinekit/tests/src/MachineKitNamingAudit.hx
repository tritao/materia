import CadKit;
import cadkit.ElementNames;
import machinekit.component.ComponentRegistry;
import machinekit.testing.PickingStationPartsFixture.PickingStationRecipesFixture;

/**
  Every MachineKit component's default geometry names its faces strongly and uniquely: a face with a weak or repeated
  name can only be found again by its shape, so a mate picked on it does not survive edits. A supplier's model is its
  STEP as shipped, with no feature history to name faces by. The audit covers the built-in recipes and, deliberately,
  the example applications' recipes, in a registry of its own so that nothing a test registered before it changes
  what it checks.
 */
class MachineKitNamingAudit {
  /**
   * Recipes with no default part: each is built from the identity of a source part, so `create()` without it is
   * rejected. Their faces are named where the sources build them.
   */
  static var NEEDS_SOURCE:Array<String> = [
    "machinekit.structural.cast-in-steel-insert",
    "machinekit.structural.linear-mount-nut-cassette",
    "machinekit.tooling.source-casting"
  ];

  public static function run():Void {
    final failures:Array<String> = [];
    final report = std.process.Environment.variable("MACHINEKIT_NAMING_AUDIT") == "print";
    final registry = PickingStationRecipesFixture.registry();
    for (type in registry.all()) {
      if (NEEDS_SOURCE.contains(type.id)) continue;
      final bad = weakFaces(registry, type.id);
      if (bad == null) continue;
      if (report && bad.length
        > 0) {
        println('naming audit ${type.id}: ${bad.length} weak or repeated:\n    ' + bad.join("\n    "));
      }
      if (bad.length > 0) failures.push('${type.id}: ${bad.slice(0, 6).join(", ")}');
    }
    if (!report && failures.length > 0) throw "MachineKitNamingAudit:\n  " + failures.join("\n  ");
  }

  /** The weak or repeated face names of `id`'s default geometry, or null when it has none. */
  static function weakFaces(registry:ComponentRegistry, id:String):Null<Array<String>> {
    final component = registry.byId(id).create();
    if (!component.hasGeometry()
      || component.geometryFidelity() == machinekit.component.GeometryFidelity.Supplier) {
      return null;
    }
    final part = component.geometry();
    final names = part.shape.elementNames(CadKit.ShapeKind.Face);
    part.close();
    final seen:Map<String, Bool> = [];
    final bad:Array<String> = [];
    for (name in names) {
      if (!ElementNames.isStrong(name) || seen.exists(name)) bad.push(name);
      seen.set(name, true);
    }
    return bad;
  }
}
