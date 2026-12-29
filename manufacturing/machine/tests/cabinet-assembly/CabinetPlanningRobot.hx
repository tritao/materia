import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.robot.ToolAxisReach;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import std.collections.ReadonlyArray;

/** Actual cabinet arm and tool datums for planning. Units are source CAD mm.
 * This owns joint-limited full-frame IK and FK, not path collision certification.
 */
class CabinetPlanningRobot {
  public final arm:CobotArm;
  public final state:AssemblyState;
  public final toolMountTtcp:AssemblyFrame;
  final joints:Array<String>;
  final limits:Array<{lower:Float, upper:Float}>;
  var q:Array<Float>;

  public function new(?source:materia.project.SceneArtifact.SceneArtifactData) {
    arm = CobotArm(Reach850);
    final tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = (source == null
      || source.robotTools == null) ? [] : source.robotTools;
    var definition:materia.assembly.AssemblyDefinition;
    if (source == null) {
      final assembly = MachineAssembly();
      assembly.include("arm", arm, AssemblyFrames.translation(0, 0, CabinetPlacementCell.TABLE_Z - 20));
      definition = assembly.definition();
    } else {
      if (source.assemblyDefinition == null || source.metresPerUnit != 0.001 || tools.length != 1)
        throw "Cabinet IK needs one actual tool and a millimetre CAD definition";
      definition = source.assemblyDefinition;
    }
    state = AssemblyState(definition, source?.assemblyState);
    joints = [for (i in 1...7) 'arm/j$i'];
    limits = [];
    for (id in joints) {
      final found = [for (j in definition.joints) if (j.id == id) j];
      if (found.length != 1 || found[0].limits == null || found[0].limits.lower == null
        || found[0].limits.upper == null) {
        throw "Planning arm lost its authored joint limits";
      }
      limits.push({lower: found[0].limits.lower, upper: found[0].limits.upper});
    }
    q = source == null ? arm.ready() : [for (id in joints) state.joint(id)];
    for (i in 0...joints.length) state.setJoint(joints[i], q[i]);
    state.forwardKinematics();
    if (source == null) {
      final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12);
      final driver = materia.machine.screwdriving.ArmScrewdrivingTool(materia.machine.screwdriving.ScrewdriverBit
        .forSocketScrew(screw, 45, 4, 0.03));
      toolMountTtcp = driver.build(arm.toolFlange).mountTFrame("tcp").raw();
    } else {
      final tool = tools[0];
      toolMountTtcp = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldConnector("arm/toolFlange", "face")),
        state.worldConnector(tool.contact.occurrence, tool.contact.connector));
    }
  }
  public function coordinates():ReadonlyArray<Float> return q;
  /** Accept an already certified joint sample; validate the whole state first. */
  public function setCoordinates(next:Array<Float>):Void {
    if (next == null || next.length != joints.length) throw "Planning arm needs its six joint coordinates";
    for (i in 0...next.length) {
      if (!Math.isFinite(next[i]) || next[i] < limits[i].lower || next[i] > limits[i].upper)
        throw "Planning arm sample is outside its authored joint limits";
    }
    q = next.copy();
    restore();
  }
  public function flange():AssemblyFrame return state.worldConnector("arm/toolFlange", "face");
  public function solveFlange(target:AssemblyFrame):Bool {
    if (target == null) return false;
    for (v in [target.x, target.y, target.z, target.qx, target.qy, target.qz, target.qw]) {
      if (!Math.isFinite(v)) return false;
    }
    if (Math.abs(target.qx * target.qx + target.qy * target.qy + target.qz * target.qz + target.qw * target.qw - 1)
      > 1e-6) {
      return false;
    }
    var solved:Null<Array<Float>>;
    try {
      final chain = {joints: joints, limits: limits, occurrence: "arm/toolFlange", connector: "face"};
      solved = ToolAxisReach.solveFrame(state, chain, target, q);
      // The dock can leave a different IK branch at a local minimum. A fresh
      // reference seed searches another solution without changing accepted q.
      // Motion still requires an independent joint-path collision certificate.
      if (solved == null) {
        solved = ToolAxisReach.solveFrame(state, chain, target, arm.ready());
      }
    }
    catch (error:Exception) {
      restore();
      throw error;
    }
    if (solved == null) {
      restore();
      return false;
    }
    q = solved;
    restore();
    return true;
  }
  public function solveToolFrame(target:AssemblyFrame):Bool
    return solveFlange(AssemblyFrames.compose(target, AssemblyFrames.inverse(toolMountTtcp)));
  function restore():Void {
    for (i in 0...joints.length) state.setJoint(joints[i], q[i]);
    state.forwardKinematics();
  }
}
