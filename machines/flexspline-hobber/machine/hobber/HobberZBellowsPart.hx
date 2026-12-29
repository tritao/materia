package hobber;

import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.enclosure.cover.WayCoverCatalog;
import materia.machine.enclosure.cover.WayCoverPlan;
import materia.machine.enclosure.cover.WayCoverSection;
import materia.machine.motion.ScrewLinearModuleSpec;
import materia.machine.enclosure.cover.WayCoverSection.WayCoverRole;
import materia.machine.component.ComponentRecipeSupport as P;
import std.thread.Once;

/** Custom RFQ version of the shared bellows: trim the end flanges to the
 * declared host face, never the nested skins. All dimensions remain ASSUMED. */
class HobberZBellowsPart extends WayCoverSection {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return WayCoverSection.recipeType().parameters()
    .filter(p -> p.name != "material").map(p -> switch p.name {
      case "row": P.choice("row", [HobberSkeleton.reference().zBellowsRow],
        HobberSkeleton.reference().zBellowsRow);
      case "section": P.choice("section", ["Box"], "Box");
      case "nesting": P.choice("nesting", ["GrowsToFixed"], "GrowsToFixed");
      case "height": P.length("height", 17.2);
      case "stroke": P.length("stroke", 210);
      case "space": P.length("space", 30);
      case "hostMax": P.length("hostMax", 24);
      case _: p;
    });
  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("machinekit.hobbing.z-bellows",
    parameters(), v -> HobberZBellowsPart(v), true, {materialEditable: false})
    .versioned(3).numbered(v -> {
      final base = WayCoverSection.purchaseNumber(WayCoverCatalog.get(v.token("row")), v.number("width"),
        v.number("height"), v.number("stroke"), v.number("space"),
        {
          open: true,
          hostMin: v.number("hostMin"),
          hostMax: v.number("hostMax"),
          hostHalfWidth: v.number("hostHalfWidth"),
          reversed: true
        });
      return if (v.token("role") == "Fixed") base else if (v.token("role") == "Moving") base + "-M" else base + "-S"
        + v.integer("level");
    }).procured(_ -> Buy(null, null, null)).requiring(v -> WayCoverSection.recipeType().requirements(v).concat([
      ProcurementCodec.requirement("flangeMaxHeight", "mm", null, v.number("hostMax"), null)
    ])));
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final shape = {
      open: v.token("section") == "Box",
      hostMin: v.number("hostMin"),
      hostMax: v.number("hostMax"),
      hostHalfWidth: v.number("hostHalfWidth"),
      reversed: v.token("nesting") == "GrowsToFixed"
    };
    final row = WayCoverCatalog.get(v.token("row"));
    final p = WayCoverPlan(row, v.number("width"), v.number("height"), v.number("stroke"), v.number("space"),
      shape);
    final choice:WayCoverRole = switch (v.token("role")) {
      case "Sleeve": Sleeve;
      case "Moving": Moving;
      case _: Fixed;
    };
    super(p, choice,
      if (choice == Fixed) p.fixedLevel() else if (choice == Moving) p.movingLevel() else v.integer("level"));
    if (choice != Sleeve) setMaterial("steel"); // Conservative end-flange/attached-skin density; custom RFQ steel end plates.
    if (p.outerHigh(level) > shape.hostMax) throw "Z bellows flange trimming would cut its skin";
  }
  override public function values():ComponentValues {
    final all = super.values();
    final out = ComponentValues();
    for (p in parameters()) {
      final value = all.get(p.name);
      if (value != null) out.set(p.name, value);
    }
    return out;
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** Custom RFQ pattern: retain complete M3 washer lands after trimming the
   * flange clear of the catalogue supports. The joint owns this single pattern. */
  override public function holes():Array<{x:Float, y:Float}> {
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(plan.row.screw);
    final half = plan.fullPlateHalf() - ScrewLinearModuleSpec.GAP,
      low = plan.row.flangeThickness + 0.2,
      edge = 1.5 * screw.diameter;
    return [for (x in [-half + plan.row.lip / 2, half - plan.row.lip / 2]) for (y in [
      low + edge,
      plan.shape.hostMax - edge
    ]) {
      x: x,
      y: y
    }];
  }
  override public function fasteningFaces():Array<BoltedFace> {
    if (role == Sleeve) return [];
    // These custom end plates are 3 mm steel, not cloth: the socket head
    // bears directly on steel. A plain washer would foul the attached skin.
    return [BoltedFace.clamped(role == Fixed ? "fixed" : "moving",
      BoltedFace.frameOf({x: 0.0, y: 0.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}, {x: 1.0, y: 0.0, z: 0.0}),
      holes(), plan.row.clearance, plan.row.flangeThickness, {size: plan.row.screw, drawn: false})];
  }
  /** The shared flange, trimmed to the host face: never the skins (checked when made). */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = super.record(b, detail);
    if (role == Sleeve || body == null) return body;
    final half = plan.fullPlateHalf() - ScrewLinearModuleSpec.GAP;
    final high = plan.shape.hostMax;
    final low = plan.row.flangeThickness + 0.2;
    final keep = b.boxBetween(-half, half, low, high, -1,
      plan.flangeSkin() + plan.row.flangeThickness + plan.row.wiper + 1);
    return b.label(b.intersect(body, keep), "Trimmed to host face");
  }
}
