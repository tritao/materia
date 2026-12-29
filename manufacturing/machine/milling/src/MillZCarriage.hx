package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.BallNut;
import std.thread.Once;

/** Welded steel carriage plate and central nut shelf. Origin: rear plate face,
 * centre X, bottom Z; +Y goes back toward the recessed screw. Nominal holes.
 */
class MillZCarriage extends MachineComponent {
  public static inline final GUSSET_HEIGHT:Float = 20;
  public static inline final SHELF_MARGIN:Float = 6;
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.choice("nutModel", ["generic1605", "SFU2005"].concat(materia.machine.motion.SfsFamilyData.models()),
      "generic1605"),
    P.length("width", 234),
    P.length("height", 160),
    P.length("thickness", 16),
    P.length("nutReach", 53),
    P.length("nutCentreZ", 80),
    P.length("nutPlate", 10),
    P.length("headBoltX", 65),
    P.length("headBoltZ", 42),
    P.length("railSpacing", 180),
    P.length("blockSpan", 32.7),
    P.text("profile", "HGH15CA")
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.z-carriage",
      parameters(),
      v -> MillZCarriage(v)).numbered(_ -> "MILL-Z-CARRIAGE"));
  }
  public static function selectedNut(model:String):materia.machine.motion.LeadScrewNut return if (model
    == "SFU2005") materia.machine.motion.SfuNut(model,
    16) else if (model.startsWith("BSC-AAM-SFSR")) materia.machine.motion.SfsNut(model) else BallNut();
  /** The `nutModel` input for an installed nut. */
  public static function nutModel(nut:materia.machine.motion.LeadScrewNut):String {
    if (nut is materia.machine.motion.SfuNut) return nut.spec.model;
    if (nut is materia.machine.motion.SfsNut) return nut.spec.model;
    if ((nut is BallNut)) return "generic1605";
    throw "Z carriage has no nut shelf for " + nut.designation;
  }
  static function guide(profile:String):materia.machine.motion.LinearRailBlock return materia.machine
    .motion.LinearRailBlock
    .metric(profile);

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    final block = guide(v.token("profile"));
    final nut = selectedNut(v.token("nutModel"));
    final width = v.number("width");
    final height = v.number("height");
    final t = v.number("thickness");
    if (width <= v.number("railSpacing") + block.spec.blockWidth || height <= 2 * v.number("blockSpan")
      + block.spec.blockLength || t <= 0 || v.number("nutReach") <= nut.flangeDiameter / 2 || v.number("nutPlate") <= 0
      || v.number("nutCentreZ") + nut.bodyLength / 2 - nut.flangeOffset - nut.flangeThickness
      - v.number("nutPlate") - GUSSET_HEIGHT <= 0) {
      throw "Z carriage leaves insufficient plate or nut-shelf material";
    }
    super("MILL-Z-CARRIAGE",
      "Welded Z carriage with central ball-nut shelf",
      v.get("material") == null ? "steel" : v.token("material"),
      false,
      v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final w = parameterNumber("width");
    final h = parameterNumber("height");
    final t = parameterNumber("thickness");
    final nut = selectedNut(parameterToken("nutModel"));
    final reach = parameterNumber("nutReach");
    final shelf = parameterNumber("nutPlate");
    final face = parameterNumber("nutCentreZ") + nut.bodyLength / 2 - nut.flangeOffset - nut.flangeThickness;
    final shelfWidth = nut.flangeDiameter + 2 * SHELF_MARGIN;
    final depth = reach + shelfWidth / 2;
    final gusset = Math.min(reach / 2, 25);
    final parts:Array<Feature> = [
      b.label(b.boxBetween(-w / 2, w / 2, -t, 0, 0, h), "Plate"),
      b.label(b.boxBetween(-shelfWidth / 2, shelfWidth / 2, 0, depth, face - shelf, face), "Nut shelf")
    ];
    for (side in [-1, 1]) {
      final x = side * (shelfWidth / 2 - 3);
      parts.push(b.label(b.boxBetween(x - 3, x + 3, 0, gusset, face - shelf - GUSSET_HEIGHT, face - shelf),
        side < 0 ? "Gusset left" : "Gusset right"));
    }
    final body = b.label(b.unionAll(parts), "Carriage");
    final up = Vector.Z();
    final back = Vector.Y();
    final tools:Array<Feature> = [b.cylinderAlong(Vector(0, reach, 0), up, nut.bodyDiameter / 2 + 0.2,
      face - shelf - 1, face + 1)];
    final labels = ["nut bore"];
    var i = 0;
    for (point in nut.boltPattern()) {
      tools.push(b.cylinderAlong(Vector(point.x, reach + point.y, 0),
        up,
        if (nut.mountScrew == "M6") 3.35 else if (nut.mountScrew == "M8") 4.5 else 2.75,
        face - shelf - 1,
        face + 1));
      labels.push('nut screw ${++i}');
    }
    final block = guide(parameterToken("profile"));
    final across = block.spec.blockHoleSpacingAcross / 2;
    final along = block.spec.blockHoleSpacingAlong / 2;
    final blockTap = block.spec.blockMountThread == "M6" ? 3.3 : 2.25;
    final span = parameterNumber("blockSpan");
    for (side in [-1, 1]) {
      for (s in [-1, 1]) {
        for (x in [-across, across]) {
          for (z in [-along, along]) {
            final px = side * parameterNumber("railSpacing") / 2 + x;
            final pz = parameterNumber("nutCentreZ") + s * span + z;
            tools.push(b.cylinderAlong(Vector(px, 0, pz), back, blockTap, -t - 1, 1));
            labels.push('block screw ${side < 0 ? "left" : "right"} ${s < 0 ? "lower" : "upper"} ${x < 0 ? "inner" : "outer"} ${z < 0 ? "low" : "high"}');
          }
        }
      }
    }
    // Blind nominal M6 taps match the head flange; retain the rear face of the carriage.
    for (x in [-parameterNumber("headBoltX"), parameterNumber("headBoltX")]) {
      for (z in [
        h / 2 - parameterNumber("headBoltZ"),
        h / 2 + parameterNumber("headBoltZ")
      ]) {
        tools.push(b.cylinderAlong(Vector(x, 0, z), back, 2.5, -t - 1, -t + 12));
        labels.push('head tap ${x < 0 ? "left" : "right"} ${z < h / 2 ? "low" : "high"}');
      }
    }
    return b.label(b.cutAll(body, tools, labels), "Nut bore, nut screws, block screws and head taps");
  }
}
