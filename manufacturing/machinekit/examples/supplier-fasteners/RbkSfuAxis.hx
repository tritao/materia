import machinekit.assembly.ScrewAxisComponents;
import machinekit.assembly.ScrewAxisLayout;
import machinekit.assembly.TwinRailScrewAxis;
import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;
import machinekit.motion.BallScrew;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.MotorMount;
import machinekit.motion.NemaStepper;
import machinekit.motion.ScrewSupportUnit;
import machinekit.motion.SfuDrawingScrew;
import machinekit.motion.SfuNut;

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
    return ScrewAxisComponents(MotorMount.of("RBK12-57", null, "vallder"),
      NemaStepper.model(motorModel),
      SfuDrawingScrew("SFU1605", layout.screwLength, BallScrew.RACE_ROOT_DIAMETER),
      SfuNut("SFU1605", BallScrew.RACE_ROOT_DIAMETER),
      ScrewSupportUnit.model("BF12", "vallder"),
      LinearRail.metric("HGH15CA", layout.railLength),
      LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER),
      motorWasher);
  }
  public function new() {
    final layout = ScrewAxisLayout();
    super(layout, componentsFor(layout), kind -> RbkAxisPart(kind), RbkAxisCoupling());
  }
}
