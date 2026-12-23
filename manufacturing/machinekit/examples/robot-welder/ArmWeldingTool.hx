import machinekit.assembly.MachineAssembly;
import machinekit.robotics.ArmTool;
import machinekit.robotics.EndEffector;
import machinekit.robotics.EndEffectorPlate;
import machinekit.robotics.RobotFlange;
import machinekit.welding.WeldingTorch;
import machinekit.welding.WeldingTorchNeck;
import machinekit.welding.WeldingTorchNozzle;

/** Welding tool for the arm's ISO 9409-1 style tool flange: an adapter plate and a MIG torch
 * with a breakaway mount. Its `tcp` working frame is the wire tip at nominal stickout, +Z along
 * the wire. The torch takes weld current, gas, wire and its trigger from a feeder, so the arm
 * publishes the `toolTcp` connector and the torch's four inlets as `torchPower`, `torchGas`,
 * `torchWire` and `torchControl`.
 */
class ArmWeldingTool implements ArmTool {
  /** The torch's inlets, as the tool and the arm name them. */
  static final INLETS:Array<{tool:String, arm:String}> = [
    {tool: "power", arm: "torchPower"},
    {tool: "gas", arm: "torchGas"},
    {tool: "wire", arm: "torchWire"},
    {tool: "control", arm: "torchControl"}
  ];

  public final bendDegrees:Float;
  public final tracking:Bool;

  public function new(bendDegrees:Float = 45, tracking:Bool = false) {
    this.bendDegrees = bendDegrees;
    this.tracking = tracking;
  }

  public function build(flange:RobotFlange):EndEffector {
    var result = new EndEffector();
    result.group("Tool interface");
    result.addComponent("plate", new EndEffectorPlate(flange));
    var torch = new WeldingTorch(bendDegrees);
    var neck = new WeldingTorchNeck(bendDegrees);
    var nozzle = new WeldingTorchNozzle(bendDegrees);
    neck.includedInPurchase(torch.bom.partNumber);
    nozzle.includedInPurchase(torch.bom.partNumber);
    result.group("Welding tool");
    result.addComponent("torch", torch);
    result.addComponent("neck", neck);
    result.addComponent("nozzle", nozzle);
    result.mount("plate", "robot");
    result.addMate("torch-mate", "fixed", "plate", "tool", "torch", "robot");
    result.addMate("neck-mate", "fixed", "torch", "neck", "neck", "base");
    result.addMate("nozzle-mate", "fixed", "neck", "nozzle", "nozzle", "base");
    for (inlet in INLETS) result.exposePort(inlet.tool, "torch", inlet.tool);
    result.workingFrame("tcp", "torch", "tcp", true);
    if (tracking) {
      var tcp = result.memberConnectorFrame("torch", "tcp");
      // Put the window beside the middle of the gas nozzle. The central ray
      // clears its front rim by the profiler's declared installation margin.
      var exposed = WeldingTorch.STICKOUT + WeldingTorch.TIP_PROTRUSION;
      var axial = exposed + 0.5 * WeldingTorch.NOZZLE_LENGTH;
      // Rays to the whole recipe-sized section must clear the nozzle,
      // including the original face traces beyond the deposited toes.
      var section = machinekit.welding.WeldingRecipe.MAX_LEG;
      var lateral = (axial * (WeldingTorch.NOZZLE_R + machinekit.sensing.LaserLineProfiler.OPTICAL_CLEARANCE)
        + (axial - exposed) * section) / exposed;
      var length = Math.sqrt(lateral * lateral + axial * axial), side = lateral / length, forward = axial / length;
      // Separate camera and projector windows provide triangulation: the
      // camera sees both faces and the projector defines a transverse sheet.
      var optical = materia.assembly.AssemblyFrames.fromRotationMatrix(lateral, 0, -axial,
        [-side, 0, forward, 0, -1, 0, forward, 0, side]);
      // Align the sheet with the CAD recipe's push angle, so finite seam
      // endpoints retain a true cross-section rather than an oblique cut.
      var push = machinekit.welding.WeldSeam.PUSH_ANGLE;
      var nx = Math.cos(push), nz = Math.sin(push), emitterX = axial * nz / nx;
      var emitterLength = Math.sqrt(emitterX * emitterX + lateral * lateral + axial * axial);
      var rx = -emitterX / emitterLength, ry = -lateral / emitterLength, rz = axial / emitterLength;
      var projector = materia.assembly.AssemblyFrames.fromRotationMatrix(emitterX, lateral, -axial,
        [rx, -nz * ry, nx, ry, nz * rx - nx * rz, 0, rz, nx * ry, nz]);
      var cameraProjector = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(optical),
        projector);
      var normal = materia.assembly.AssemblyFrames.transformVector(cameraProjector, 0, 0, 1);
      // Order the section across the corner, along the torch's lateral axis.
      // A projector-window axis can run almost normal to one face trace,
      // interleaving its samples with unrelated surfaces in the profile.
      var axis = materia.assembly.AssemblyFrames.transformVector(materia.assembly.AssemblyFrames.inverse(optical), 0,
        1, 0);
      var offset = (normal.x * cameraProjector.x + normal.y * cameraProjector.y + normal.z * cameraProjector.z) / 1000;
      var calibration = new sensorkit.LaserCalibration(1024, 256, 0.4, 0.02, 0.25,
        new sensorkit.LaserProfile.LaserPoint(normal.x, normal.y, normal.z), offset,
        new sensorkit.LaserProfile.LaserPoint(axis.x, axis.y, axis.z), 0.01);
      result.addComponent("profiler", new machinekit.sensing.LaserLineProfiler(calibration));
      result.addComponent("projector", new machinekit.sensing.LaserLineProjector());
      result.addMemberConnector("torch", "profilerMount", materia.assembly.AssemblyFrames.compose(tcp, optical));
      result.addMemberConnector("torch", "projectorMount", materia.assembly.AssemblyFrames.compose(tcp, projector));
      result.addMate("profiler-mate", "fixed", "torch", "profilerMount", "profiler", "mount");
      result.addMate("projector-mate", "fixed", "torch", "projectorMount", "projector", "mount");
    }
    return result;
  }

  public function expose(arm:MachineAssembly):Void {
    arm.exposeConnector("toolTcp", "tool/torch", "tcp");
    for (inlet in INLETS) arm.exposePort(inlet.arm, "tool/torch", inlet.tool);
  }
}
