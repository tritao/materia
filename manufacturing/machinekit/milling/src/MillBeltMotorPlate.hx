package machinekit.milling;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** X return-drive motor plate, across X, shaft along Y, bottom Z=0.
 * Fits a machined saddle recess; its pilot and bolt holes follow the selected motor's flange.
 */
class MillBeltMotorPlate extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.belt-motor-plate",
      [ComponentRecipeSupport.choice("motor",
      machinekit.motion.LeadshineServo.catalog().designations(),
      "ELM2H-0400LA60F")],
      v -> MillBeltMotorPlate(v.token("motor"))).numbered(v -> 'MILL-X-RETURN-PLATE-${v.token("motor")}'));
  }
  public function new(public final motor:String = "ELM2H-0400LA60F") {
    super("MILL-X-RETURN-MOTOR-PLATE-" + motor,
      'Recessed X motor plate for $motor',
      "steel",
      false,
      ComponentValues().setToken("motor", motor));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final tools:Array<cadkit.parametric.Feature> = [];
    final labels:Array<String> = [];
    function through(r:Float, y0:Float, y1:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(cadkit.modeling.Vector(x, 0, z), cadkit.modeling.Vector.Y(), r, y0, y1));
      labels.push(label);
    }
    through(8.5, -7, 7, 0, 40, "shaft clearance");
    final m = machinekit.motion.AxisMotor.of(machinekit.motion.LeadshineServo.model(motor)).flange;
    through((m.pilotDiameter + 0.2) / 2, -7, -6 + m.pilotHeight + 0.2, 0, 40, "pilot");
    for (k => p in m.holes) through(m.holeDiameter / 2, -7, 7, p.x, 40 + p.y, 'motor bolt ${k + 1}');
    var anchor = 0;
    for (x in [-32.0, 32.0]) {
      for (z in [10.0, 70.0]) through(3.3, -7, 7, x, z, 'anchor ${++anchor}');
    }
    return b.label(b.cutAll(b.label(b.boxBetween(-43, 43, -6, 6, 0, 80), "Plate"), tools, labels), "Bores and bolts");
  }
}
