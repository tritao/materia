import materia.machine.assembly.ScrewAxisComponents;
import materia.machine.assembly.ScrewAxisLayout;
import materia.machine.assembly.TwinRailScrewAxis;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;
import materia.machine.motion.BallScrew;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorMount;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuDrawingScrew;
import materia.machine.motion.SfuNut;

/** Original worked Vallder axis, retaining its saved fabrication and coupling identities. */
class RbkSfuAxis extends TwinRailScrewAxis {
  public static function registry():ComponentRegistry {
    final r = MachineKitComponents.standard();
    r.register(RbkAxisPart.recipeType());
    r.register(RbkAxisCoupling.axisRecipeType());
    return r;
  }
  public static function componentsFor(layout:ScrewAxisLayout,
      motorModel:String = "OPENBUILDS-NEMA23-56",
      motorWasher:Bool = true):ScrewAxisComponents {
    return ScrewAxisComponents({
      mount: MotorMount.of("RBK12-57", null, "vallder"),
      motor: NemaStepper.model(motorModel),
      screw: SfuDrawingScrew("SFU1605", layout.screwLength, BallScrew.RACE_ROOT_DIAMETER),
      nut: SfuNut("SFU1605", BallScrew.RACE_ROOT_DIAMETER),
      support: ScrewSupportUnit.model("BF12", "vallder"),
      rail: LinearRail.metric("HGH15CA", layout.railLength),
      block: LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER),
      motorWasher: motorWasher
    });
  }
  public function new() {
    final layout = ScrewAxisLayout();
    super(layout, componentsFor(layout), kind -> RbkAxisPart(kind), RbkAxisCoupling());
  }
}
