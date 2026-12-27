package pickingstation;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Simplified pick indicator housing, light, quantity display, and confirmation target. */
class PickIndicator extends MachineComponent {
  override public function componentType():Null<machinekit.component.ComponentType> return PickingStationRecipes.indicator();
  override public function values():machinekit.component.ComponentValues return PickingStationRecipes.values(this);
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final confirmationDiameter:Float;

  public function new(width:Float = 70, depth:Float = 24, height:Float = 48, confirmationDiameter:Float = 18) {
    if (!positive(width) || !positive(depth) || !positive(height)
      || !positive(confirmationDiameter)) {
      throw "Pick indicator dimensions must be finite and positive";
    }
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.confirmationDiameter = confirmationDiameter;
    super('PICK-INDICATOR-${fmt(width)}', 'Pick indicator housing with light, quantity display, and confirm target');
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("confirmation", ConnectorRole.Face, AssemblyFrames.axial(0, -depth / 2, height * 0.25));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var housing = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "housing");
    if (detail == Envelope) return housing;
    var display = b.label(b.boxBetween(-width * 0.31, width * 0.31, -depth / 2 - 2, -depth / 2, height * 0.48,
      height * 0.68), "display");
    return b.label(b.unionAll([
      housing,
      display,
      b.label(b.cylinderAlong(new Vector(0, 0, height * 0.78), Vector.Y(), width * 0.12, -depth / 2 - 3, -depth / 2),
        "light"),
      b.label(b.cylinderAlong(new Vector(0, 0, height * 0.22), Vector.Y(), confirmationDiameter / 2, -depth / 2 - 3,
        -depth / 2), "confirmation")
    ]), "Pick indicator");
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}
