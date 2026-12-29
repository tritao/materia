import hobber.HobberSkeleton;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.ErobActuator;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;

class HobberAHead extends HobberUnit {
  public final swivel:ErobActuator;
  public function new(skeleton:HobberSkeleton) {
    super("aHead", skeleton);
    swivel = ErobActuator(100, 20, true, "A", ComponentValues().setNumber("brakeHoldingTorque",
      FlexsplineHobber.A_BRAKE_HOLDING), layout.swivelRange, FlexsplineHobber.A_ACCELERATION);
    swivel.setJointJerkLimit(swivel.jointId, FlexsplineHobber.A_JERK,
      "commissioning assumption, not a vendor rating: the swivel positions the hob before the cut and reaches its assumed acceleration in no less than 0.1 s; replace with the maker's torque slew or a measurement");
    include("swivel", swivel, heights.swivel);
    externalMate("swivel-mount", "swivel/housing", "zAxis", "saddle",
      F.alongY(0, layout.swivelNativeX + 6, heights.hobCentreZ, 0, 1, 0));
    host("output", "swivel/output");
    exposePort("bus", "swivel/housing", "bus");

  }

}
