package materia.machine.robotics;

import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.SolenoidValve;

/** Pneumatic two-jaw tool for a cobot flange. The jaws and cylinder remain real
 * assembly members; the controller exposes one close command and the simulator
 * pulses the cylinder valve's two digital coil outputs. */
class ArmGripperTool implements ArmTool {
  public static inline final TCP_PART:String = "tool/gripper/body";
  public final spec:ParallelGripperSpec;

  public function new(size:Int = 32,
      expectedPartWidth:Float = 60,
      fingerLength:Float = 60,
      openingTravel:Float = 16,
      supportStep:Bool = false,
      fingerPadContactTimeConstantSec:Float = ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC,
      fingerPadContactDampingRatio:Float = 1.0) {
    this.spec = ParallelGripperSpec(size,
      expectedPartWidth,
      fingerLength,
      openingTravel,
      {
        supportStep: supportStep,
        contactTimeConstantSec: fingerPadContactTimeConstantSec,
        contactDampingRatio: fingerPadContactDampingRatio
      });
  }

  public function expose(arm:MachineAssembly):Void {
    arm.exposeConnector("toolContact", "tool/gripper/body", "tcp");
    arm.exposePort("compressedAir", "tool/valve", "P");
  }

  public function build(flange:RobotFlange):EndEffector {
    final gripper = ParallelGripper(spec);
    // Port A is cylinder extension (jaw closure). A double valve rests at B,
    // leaving the tool open until its controller requests a grasp.
    final valve = SolenoidValve(true, false);
    final result = EndEffector();
    result.withGroup("Mounting", () -> result.addComponent("plate", EndEffectorPlate(flange)));
    result.mount("plate", "robot");
    result.includeAsGroup("Gripper", "gripper", gripper);
    result.withGroup("Pneumatics", () -> result.addComponent("valve", valve));
    result.addMate("gripper-mount", "fixed", "plate", "tool", "gripper/body", "mount");
    result.addMate("valve-mount", "fixed", "gripper/body", "valveSeat", "valve", "mount");
    final poses = result.solvedPoses();
    result.withGroup("Pneumatics", () -> {
      for (outlet in ["A", "B"]) {
        GripperAirRouting.add(result, poses, "gripper", "valve", spec, outlet,
          "airHose" + outlet);
      }
    });
    result.exposePort("close", "gripper/body", "close");
    result.exposePort("open", "gripper/body", "open");
    result.exposePort("compressedAir", "valve", "P");
    result.addCylinder("jaw-cylinder", "gripper/jaw-left-slide", "gripper/cylinder", "valve");
    result.workingFrame("contact", "gripper/body", "tcp", true);
    return result;
  }

}
