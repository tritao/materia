package pickingstation;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;

/** Small adjustable foot used by the example rack. */
class AdjustableFoot extends MachineComponent {
  override public function componentType():Null<machinekit.component.ComponentType> return PickingStationRecipes.foot();
  override public function values():machinekit.component.ComponentValues return PickingStationRecipes.values(this);
  public final diameter:Float;
  public final height:Float;

  public function new(diameter:Float = 35, height:Float = 25) {
    if (!Math.isFinite(diameter) || !Math.isFinite(height)
      || diameter <= 0 || height <= 0) {
      throw "Adjustable foot dimensions must be finite and positive";
    }
    this.diameter = diameter;
    this.height = height;
    super('ADJUSTABLE-FOOT-${fmt(diameter)}', 'Simplified adjustable machine foot', "steel");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.label(b.unionAll([
    b.label(b.cylinderZ(diameter / 2, 0, Math.min(8, height)), "pad"),
    b.label(b.cylinderZ(diameter * 0.22, Math.min(7, height - 1), height), "stem")
  ]), "Adjustable foot");

  static function fmt(value:Float):String return '${value.roundTo(1)}';
}
