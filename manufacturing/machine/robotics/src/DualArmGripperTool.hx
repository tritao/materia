package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.FluidManifold;
import materia.machine.fluid.pneumatic.SolenoidValve;

/** Mounting, finger and camera options for `DualArmGripperTool`. */
typedef DualArmGripperOptions = {
  ?supportStep:Bool,
  ?fingerDepth:Float,
  ?fingerWidth:Float,
  ?adapterThicknessMm:Float,
  ?secondSpec:ParallelGripperSpec,
  ?withCamera:Bool
}

/** Two independently valved parallel grippers mounted at right angles on one wrist plate. */
class DualArmGripperTool implements ArmTool {
  public static inline final VALVE_COUNT:Int = 2;
  public static inline final VALVE_COIL_OUTPUTS:Int = VALVE_COUNT * 2;
  public static inline final GRIPPER_A_BODY:String = "tool/gripperA/body";
  public static inline final GRIPPER_B_BODY:String = "tool/gripperB/body";
  public static inline final TOOL_CHANNEL_A:String = "arm/tool/gripperA/body.close";
  public static inline final TOOL_CHANNEL_B:String = "arm/tool/gripperB/body.close";
  /** Assumed free edge clearance between the two separately valved gripper envelopes. */
  public static inline final INTER_GRIPPER_CLEARANCE_MM:Float = 15.0;

  public final spec:ParallelGripperSpec;
  /** B can handle a different commissioned part width from A. */
  public final specB:ParallelGripperSpec;
  /** Half-spacing of opposing stations on the adapter's tool bolt circle. */
  public final mountOffsetMm:Float;
  /** Actual thickness of the flange adapter plate, including the assumed wrist stand-off. */
  public final adapterThicknessMm:Float;
  /** Conservative projected envelopes including the cylinder and routed air lines, in mm. */
  public final envelopeWidthMm:Float;
  public final envelopeDepthMm:Float;
  /** Whether a depth camera hangs beside the grippers, looking along the approach axis. */
  public final withCamera:Bool;
  /** The camera's centre along the plate's +Y: past both grippers' projected envelope by the edge gap. */
  public final cameraCentreYMm:Float;

  public function new(size:Int = 32,
      expectedPartWidth:Float = 60,
      fingerLength:Float = 60,
      openingTravel:Float = 16,
      ?options:DualArmGripperOptions) {
    final withCamera = options?.withCamera ?? false;
    this.withCamera = withCamera;
    spec = ParallelGripperSpec(size,
      expectedPartWidth,
      fingerLength,
      openingTravel,
      {
        supportStep: options?.supportStep ?? false,
        fingerDepth: options?.fingerDepth,
        fingerWidth: options?.fingerWidth
      });
    specB = options?.secondSpec ?? spec;
    this.adapterThicknessMm = options?.adapterThicknessMm ?? 12.0;
    if (!Math.isFinite(this.adapterThicknessMm)
      || this.adapterThicknessMm <= 0) {
      throw "Dual gripper adapter thickness must be finite and positive";
    }
    final valve = SolenoidValve(true, false);
    var inwardReach = 0.0;
    var crossAxisReach = 0.0;
    for (grip in [spec, specB]) {
      inwardReach = Math.max(inwardReach,
        Math.max(grip.openJawCentre() + grip.jawWidth / 2,
        Math.max(grip.bodyWidth / 2, grip.valveSeatX() + valve.bodyWidth / 2)));
      crossAxisReach = Math.max(crossAxisReach, grip.supportSideReach());
    }
    // The grippers sit opposite one another on one diameter and turn 90 degrees.
    // Their inward X projections clear by the assumed edge gap.
    mountOffsetMm = (inwardReach + crossAxisReach + INTER_GRIPPER_CLEARANCE_MM) / 2;
    final hoseSideEnvelope = Math.max(GripperAirRouting.sideReach(spec), GripperAirRouting.sideReach(specB));
    var jawAxisMin = 0.0;
    var jawAxisMax = 0.0;
    for (grip in [spec, specB]) {
      jawAxisMin = Math.min(jawAxisMin, grip.cylinderStartX());
      jawAxisMax = Math.max(jawAxisMax,
        Math.max(grip.bodyWidth / 2,
        Math.max(grip.openJawCentre() + grip.jawWidth / 2, grip.valveSeatX() + valve.bodyWidth / 2)));
    }
    final sideMin = -hoseSideEnvelope;
    final sideMax = Math.max(spec.supportSideReach(), specB.supportSideReach());
    // A sits at -X with its cylinder outward; B sits at +X turned 90°,
    // with its hose branch outward. Union their projected part envelopes.
    envelopeWidthMm = 2 * mountOffsetMm + hoseSideEnvelope - jawAxisMin;
    // The envelope's +Y side holds no cylinder, so it is the narrow one; a camera hangs past it.
    cameraCentreYMm = Math.max(sideMax, jawAxisMax) + INTER_GRIPPER_CLEARANCE_MM
      + materia.machine.control.vision.DepthCamera.HOUSING_MM / 2;
    final positiveY = withCamera ? cameraCentreYMm + materia.machine.control.vision.DepthCamera.HOUSING_MM / 2
      : Math.max(sideMax, jawAxisMax);
    envelopeDepthMm = positiveY - Math.min(sideMin, jawAxisMin);
  }

  public function expose(arm:MachineAssembly):Void {
    arm.exposeConnector("toolContactA", "tool/gripperA/body", "tcp");
    arm.exposeConnector("toolContactB", "tool/gripperB/body", "tcp");
    arm.exposePort("compressedAir", "tool/manifold", "input");
  }

  public function build(flange:RobotFlange):EndEffector {
    final result = EndEffector();
    // The opposing tool-bolt holes are also the two gripper mount stations.
    final plate = EndEffectorPlate(flange, adapterThicknessMm, 2 * mountOffsetMm, 4);
    result.addComponent("plate", plate);
    result.mount("plate", "robot");
    final seatA = plate.connector("toolBolt3").frame;
    final seatB = AssemblyFrames.compose(plate.connector("toolBolt1").frame,
      AssemblyFrame(0, 0, 0, 0, Math.sin(Math.PI / 4), 0, Math.cos(Math.PI / 4)));
    result.addMemberConnector("plate", "gripperASeat", seatA);
    result.addMemberConnector("plate", "gripperBSeat", seatB);
    result.include("gripperA", ParallelGripper(spec));
    result.include("gripperB", ParallelGripper(specB));
    // Each body's logical open/close inputs are supplied at the tool boundary,
    // just as they are for the single-gripper tool. The runtime binds these
    // independent controls to the corresponding valve coils.
    result.exposePort("gripperA/open", "gripperA/body", "open");
    result.exposePort("gripperA/close", "gripperA/body", "close");
    result.exposePort("gripperB/open", "gripperB/body", "open");
    result.exposePort("gripperB/close", "gripperB/body", "close");
    result.addMate("gripper-a-mount", "fixed", "plate", "gripperASeat", "gripperA/body", "mount");
    result.addMate("gripper-b-mount", "fixed", "plate", "gripperBSeat", "gripperB/body", "mount");
    result.addComponent("valveA", SolenoidValve(true, false));
    result.addComponent("valveB", SolenoidValve(true, false));
    result.addMate("valve-a-mount", "fixed", "gripperA/body", "valveSeat", "valveA", "mount");
    result.addMate("valve-b-mount", "fixed", "gripperB/body", "valveSeat", "valveB", "mount");
    result.addComponent("manifold", FluidManifold(Pneumatic, 2), AssemblyFrames.translation(0, 0, 24));
    result.addMate("manifold-mount", "fixed", "plate", "tool", "manifold", "mount");
    result.connectPorts("manifold-valve-a", "manifold", "out1", "valveA", "P");
    result.connectPorts("manifold-valve-b", "manifold", "out2", "valveB", "P");
    final poses = result.solvedPoses();
    for (name in ["A", "B"]) {
      final valve = name == "A" ? "valveA" : "valveB";
      final gripper = name == "A" ? "gripperA" : "gripperB";
      for (outlet in ["A", "B"]) {
        GripperAirRouting.add(result,
          poses,
          gripper,
          valve,
          name == "A" ? spec : specB,
          outlet,
          'airHose$valve$outlet');
      }
      result.addCylinder('jaw-cylinder-$name', gripper + "/jaw-left-slide", gripper + "/cylinder", valve);
    }
    result.exposePort("compressedAir", "manifold", "input");
    if (withCamera) {
      // The camera hangs on the free tool bolt nearest +Y, its bracket reaching past the grippers.
      final bolt = plate.connector("toolBolt2").frame.y >= plate.connector("toolBolt4").frame.y
        ? "toolBolt2" : "toolBolt4";
      final boltY = plate.connector(bolt).frame.y;
      if (!(boltY > 0)) throw "Dual gripper camera needs a tool bolt on the plate's +Y side";
      result.addComponent("cameraBracket", materia.machine.control.vision.CameraBracket(cameraCentreYMm - boltY));
      result.addMate("camera-bracket-mount", "fixed", "plate", bolt, "cameraBracket", "mount");
      result.addComponent("camera", materia.machine.control.vision.DepthCamera());
      result.addMate("camera-mount", "fixed", "cameraBracket", "camera", "camera", "mount");
    }
    result.workingFrame("contactA", "gripperA/body", "tcp", true);
    result.workingFrame("contactB", "gripperB/body", "tcp");
    return result;
  }

}
