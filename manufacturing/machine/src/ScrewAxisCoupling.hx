package materia.machine.assembly;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.motion.ShaftCoupling;
import std.thread.Once;

/** Existing rigid sleeve generator, 6.35/10 bores, D25 L40. Installed engagement
 * 8.6 mm motor and 11.5 mm screw; 19.9 mm gap. Reference design, no supplier SKU.
 */
class ScrewAxisCoupling extends ShaftCoupling {
  static final recipe = Once<ComponentType>();
  public function new(public final motorShaftLength:Float = 20.6) {
    super(6.35, 10, 25, 40, [{z: 6.0, angle: Math.PI / 2}, {z: 34.0, angle: Math.PI / 2}]);
    if (!Math.isFinite(motorShaftLength)
      || motorShaftLength < 20 || motorShaftLength > 27) {
      throw "Unsupported motor shaft engagement";
    }
    addConnector("motorEnd", Axis, AssemblyFrames.axial(0, 0, motorShaftLength - 12));
    addConnector("screwEnd", Axis, AssemblyFrames.axial(0, 0, 28.5));
  }
  public static function axisRecipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.assembly.screw-axis-coupling",
      [ComponentRecipeSupport.length("motorShaftLength", 20.6)],
      v -> ScrewAxisCoupling(v.number("motorShaftLength")),
      true).procured(_ -> Buy(null, null, null)));
  }
  override public function componentType():Null<ComponentType> return axisRecipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("motorShaftLength",
    motorShaftLength).setToken("material",
    materialSpec());
}
