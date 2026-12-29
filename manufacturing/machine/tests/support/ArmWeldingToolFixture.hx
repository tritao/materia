package materia.machine.testing;

import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.RobotFlange;
import materia.machine.welding.WeldingTorch;
import materia.machine.welding.WeldingTorchNeck;
import materia.machine.welding.WeldingTorchNozzle;

/** Welding tool for the arm's ISO 9409-1 style tool flange: an adapter plate and a MIG torch
 * with a breakaway mount. Its `tcp` working frame is the wire tip at nominal stickout, +Z along
 * the wire. The torch takes weld current, gas, wire and its trigger from a feeder, so the arm
 * publishes the `toolTcp` connector and the torch's four inlets as `torchPower`, `torchGas`,
 * `torchWire` and `torchControl`.
 */
class ArmWeldingToolFixture implements ArmTool {
  /** The torch's inlets, as the tool and the arm name them. */
  static final INLETS:Array<{tool:String, arm:String}> = [
    {tool: "power", arm: "torchPower"},
    {tool: "gas", arm: "torchGas"},
    {tool: "wire", arm: "torchWire"},
    {tool: "control", arm: "torchControl"}
  ];

  public function new(public final bendDegrees:Float = 45, public final tracking:Bool = false) {}

  public function build(flange:RobotFlange):EndEffector {
    final result = EndEffector();
    result.group("Tool interface");
    result.addComponent("plate", EndEffectorPlate(flange));
    final torch = WeldingTorch(bendDegrees);
    final neck = WeldingTorchNeck(bendDegrees);
    final nozzle = WeldingTorchNozzle(bendDegrees);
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
      final tcp = result.memberConnectorFrame("torch", "tcp");
      final exposed = WeldingTorch.STICKOUT + WeldingTorch.TIP_PROTRUSION;
      final axial = exposed + 0.5 * WeldingTorch.NOZZLE_LENGTH;
      final section = materia.machine.welding.WeldingRecipe.MAX_LEG;
      final lateral = (axial * (WeldingTorch.NOZZLE_R + materia.cadbridge.robot.LaserLineProfiler.OPTICAL_CLEARANCE)
        + (axial - exposed) * section) / exposed;
      final length = Math.sqrt(lateral * lateral + axial * axial);
      final side = lateral / length;
      final forward = axial / length;
      final optical = materia.assembly.AssemblyFrames.fromRotationMatrix(lateral, 0, -axial,
        [-side, 0, forward, 0, -1, 0, forward, 0, side]);
      final push = materia.machine.welding.WeldSeam.PUSH_ANGLE;
      final nx = Math.cos(push);
      final nz = Math.sin(push);
      final emitterX = axial * nz / nx;
      final emitterLength = Math.sqrt(emitterX * emitterX + lateral * lateral + axial * axial);
      final rx = -emitterX / emitterLength;
      final ry = -lateral / emitterLength;
      final rz = axial / emitterLength;
      final projector = materia.assembly.AssemblyFrames.fromRotationMatrix(emitterX, lateral, -axial,
        [rx, -nz * ry, nx, ry, nz * rx - nx * rz, 0, rz, nx * ry, nz]);
      final cameraProjector = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(optical),
        projector);
      final normal = materia.assembly.AssemblyFrames.transformVector(cameraProjector, 0, 0, 1);
      final axis = materia.assembly.AssemblyFrames.transformVector(materia.assembly.AssemblyFrames.inverse(optical), 0,
        1, 0);
      final offset =
        (normal.x * cameraProjector.x + normal.y * cameraProjector.y + normal.z * cameraProjector.z) / 1000;
      final calibration = materia.sensor.laser.LaserCalibration(1024, 256, 0.4, 0.02, 0.25, {
        normal: materia.sensor.laser.LaserProfile.LaserPoint(normal.x, normal.y, normal.z),
        offsetMeters: offset,
        axis: materia.sensor.laser.LaserProfile.LaserPoint(axis.x, axis.y, axis.z),
        maxSurfaceStepMeters: 0.01
      });
      result.addComponent("profiler", materia.cadbridge.robot.LaserLineProfiler(calibration));
      result.addComponent("projector", materia.cadbridge.robot.LaserLineProjector());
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
