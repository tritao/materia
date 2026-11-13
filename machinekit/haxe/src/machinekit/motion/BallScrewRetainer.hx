package machinekit.motion;

import materia.assembly.AssemblyFrames;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;

/** Generic notched retaining nut and washer, assumed dimensions, not a selected bearing locknut.
 * Local Z=0 is the motor-side face; the washer bears at Z=5. */
class BallScrewRetainer extends MachineComponent {
  public static inline var STATION:Float = 20;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType(
      "machinekit.motion.ballscrew-retainer",
      [],
      _ -> new BallScrewRetainer()
    ).numbered(_ -> "BALLSCREW-D12-RETAINER-ASSUMED"));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  public function new() {
    super(
      "BALLSCREW-D12-RETAINER-REFERENCE",
      "12 mm screw retaining nut and washer (assumed)",
      "steel",
      false,
      new ComponentValues()
    );
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("bearingFace", Mount, AssemblyFrames.axial(0, 0, 5));
  }
  override public function hasGeometry():Bool return true;
  /** Turned: the retaining nut and its washer on the bore; the preview cuts the four spanner notches. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    var body = b.label(new cadkit.parametric.recording.Outline(6.1, 0).line(10, 0).line(10, 4).line(10.5, 4).line(10.5, 5).line(6.1, 5).close("bore")
      .turned(b), "Nut and washer");
    if (detail != Preview) return body;
    return b.label(b.cutAll(body, [for (axis in 0...4) {
      var x = 10 * Math.cos(axis * Math.PI / 2), y = 10 * Math.sin(axis * Math.PI / 2), hx = axis % 2 == 0 ? 2.0 : 1.5, hy = axis % 2 == 0 ? 1.5 : 2.0;
      b.boxBetween(x - hx, x + hx, y - hy, y + hy, -0.1, 4.1);
    }]), "Spanner notches");
  }
}
