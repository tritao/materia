package pickingstation;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;

/** Flat sheet shelf with separate supports and a front retaining lip. */
class ShelfAssembly extends MachineComponent {
  override public function componentType():Null<machinekit.component.ComponentType> return PickingStationRecipes.shelf();
  override public function values():machinekit.component.ComponentValues return PickingStationRecipes.values(this);
  public final width:Float;
  public final depth:Float;
  public final thickness:Float;
  public final inclinationDegrees:Float;
  public static inline var RETAINING_LIP_HEIGHT:Float = 55;
  public static inline var RETAINING_LIP_THICKNESS:Float = 18;

  public function new(width:Float, depth:Float, thickness:Float = 18, inclinationDegrees:Float = 0) {
    if (!positive(width)
      || !positive(depth) || !positive(thickness)) throw "Shelf dimensions must be finite and positive";
    if (!Math.isFinite(inclinationDegrees)
      || Math.abs(inclinationDegrees) > 30) throw "Shelf inclination must be between -30 and 30 degrees";
    this.width = width;
    this.depth = depth;
    this.thickness = thickness;
    this.inclinationDegrees = inclinationDegrees;
    super('SHELF-${fmt(width)}x${fmt(depth)}', 'Sheet shelf with supports and retaining lip', "birch plywood");
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("support", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var panel = b.label(box(width, depth, thickness, 0, 0, 0), "Panel");
    if (detail == Envelope) return incline(b, panel);
    var supportWidth = Math.min(40, width / 4);
    var supportHeight = Math.max(20, thickness * 1.5);
    var supportDepth = Math.max(20, depth - 30);
    var supportA = b.label(box(supportWidth, supportDepth, supportHeight, -width / 2 + supportWidth, 0, -supportHeight),
      "Left support");
    var supportB = b.label(box(supportWidth, supportDepth, supportHeight, width / 2 - supportWidth, 0, -supportHeight),
      "Right support");
    var lip = b.label(box(width, RETAINING_LIP_THICKNESS, RETAINING_LIP_HEIGHT, 0,
      -depth / 2 + RETAINING_LIP_THICKNESS / 2, thickness), "Retaining lip");
    return incline(b, b.label(b.unionAll([panel, supportA, supportB, lip]), "Shelf"));
  }

  /** `feature` turned about X by the shelf's inclination. */
  function incline(b:cadkit.parametric.recording.DocumentBuilder,
      feature:cadkit.parametric.Feature):cadkit.parametric.Feature {
    if (inclinationDegrees == 0) return feature;
    return b.label(b.rotate(feature, new cadkit.modeling.Vector(0, 0, 0), cadkit.modeling.Vector.X(),
      inclinationDegrees * Math.PI / 180), "Inclined");
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return Std.string(Math.round(value * 10) / 10);
}
