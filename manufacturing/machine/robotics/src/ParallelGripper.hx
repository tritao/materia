package materia.machine.robotics;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.PneumaticCylinder;
import materia.machine.structural.BlockBracket;

/** A complete, assumed double-acting pneumatic parallel gripper. One cylinder moves
 * the left jaw; the second jaw follows through a mirrored mechanical coupling. */
class ParallelGripper extends MachineAssembly {
  public static inline final FINGER_LEFT:String = "fingerLeft";
  public static inline final FINGER_RIGHT:String = "fingerRight";

  public function new(public final spec:ParallelGripperSpec) {
    super();
    if (spec == null) throw "Parallel gripper assembly needs one assumed size specification";
    final body = ParallelGripperBody(spec);
    final left = ParallelGripperJaw(spec, -1);
    final right = ParallelGripperJaw(spec, 1);
    final cylinder:PneumaticCylinder = spec.cylinder();
    final cushion = cylinder.endStopCompliance;
    withGroup("Guide and jaws", () -> {
      addComponent("body", body);
      addComponent("jawLeft", left);
      addComponent("jawRight", right);
      addComponent("rod", cylinder.movingRod());
    });
    withGroup("Fingers", () -> {
      addComponent(FINGER_LEFT, ParallelGripperFinger(spec, -1));
      addComponent(FINGER_RIGHT, ParallelGripperFinger(spec, 1));
    });
    addMateOnAxis("jaw-left-slide",
      "prismatic",
      "body",
      "leftGuide",
      "jawLeft",
      "start",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: 0, upper: spec.jawTravel(), velocity: spec.cylinderSpeed, effort: null, overtravel: cushion}
      });
    addMateOnAxis("jaw-right-slide",
      "prismatic",
      "body",
      "rightGuide",
      "jawRight",
      "start",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: -spec.jawTravel(), upper: 0, velocity: spec.cylinderSpeed, effort: null, overtravel: cushion}
      });
    addCoupling("jaw-mirror", "jaw-left-slide", "jaw-right-slide", -1);
    addMate("finger-left-mount", "fixed", "jawLeft", "fingerSeat", FINGER_LEFT, "mount");
    addMate("finger-right-mount", "fixed", "jawRight", "fingerSeat", FINGER_RIGHT, "mount");
    final cylinderPose = AssemblyFrames.compose(AssemblyFrames.translation(spec.cylinderStartX(), 0,
      spec.cylinderAxisZ()),
      AssemblyFrames.turnY(Math.PI / 2));
    withGroup("Actuator", () -> addComponent("cylinder", cylinder, cylinderPose));
    // A side bracket carries the barrel without blocking its underside air ports.
    final supportZ = spec.cylinderAxisZ() - cylinder.bodyWidth / 2;
    final outsideY = spec.supportSideReach();
    final bracket = BlockBracket("gripper cylinder support",
      [
        {
          min: [spec.cylinderStartX(), spec.bodyDepth / 2, supportZ],
          max: [
            -spec.bodyWidth / 2 + ParallelGripperSpec.CYLINDER_BRACKET_LAP,
            outsideY,
            spec.bodyLength - spec.jawHeight - ParallelGripperSpec.GUIDE_TONGUE_HEIGHT
          ]
        },
        {
          min: [spec.cylinderStartX(), cylinder.bodyWidth / 2, supportZ],
          max: [spec.cylinderStartX() + cylinder.bodyLength, outsideY, spec.cylinderAxisZ() + 1]
        }
      ]);
    withGroup("Actuator", () -> addComponent("cylinderBracket", bracket));
    final bracketSeat = AssemblyFrames.axial(
      -spec.bodyWidth / 2 + ParallelGripperSpec.CYLINDER_BRACKET_LAP / 2,
      spec.bodyDepth / 2,
      supportZ + ParallelGripperSpec.CYLINDER_BRACKET_LAP);
    addMemberConnector("body", "cylinderBracketSeat", bracketSeat);
    addMemberConnector("cylinderBracket", "mount", bracketSeat);
    addMemberConnector("cylinderBracket", "cylinderSeat", body.connector("cylinderMount").frame);
    addMate("cylinder-bracket-mount", "fixed", "body", "cylinderBracketSeat", "cylinderBracket", "mount");
    addMate("cylinder-mount", "fixed", "cylinderBracket", "cylinderSeat", "cylinder", "mount");
    addMate("cylinder-rod-guide", "fixed", "jawLeft", "rodMount", "rod", "mount");
    // Two routed services are connected by the valve in the tool that mounts this assembly.
    exposePort("airA", "cylinder", "A");
    exposePort("airB", "cylinder", "B");
    exposePort("open", "body", "open");
    exposePort("close", "body", "close");
    exposeConnector("mount", "body", "mount");
    exposeConnector("tcp", "body", "tcp");
    addSwitch("jaw-open",
      "jaw-left-slide",
      {lower: -cushion, upper: ParallelGripperSpec.SWITCH_EDGE_CLEARANCE, velocity: null, effort: null},
      0.25);
    addSwitch("jaw-closed-empty",
      "jaw-left-slide",
      {
        lower: spec.jawTravel() - ParallelGripperSpec.SWITCH_EDGE_CLEARANCE,
        upper: spec.jawTravel() + cushion,
        velocity: null,
        effort: null
      },
      0.25);
    final gripWindow = spec.grippedTravelWindow();
    addSwitch("gripped",
      "jaw-left-slide",
      {lower: gripWindow.lower, upper: gripWindow.upper, velocity: null, effort: null},
      0.25);
  }
}
