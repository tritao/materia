import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.robot.ToolAxisReach;

/** Actual cabinet arm and tool datums for planning. Units are source CAD mm.
 * This owns joint-limited full-frame IK and FK, not path collision certification.
 */
class CabinetPlanningRobot {
  public final arm:CobotArm;
  public final state:AssemblyState;
  public final driverMountTtcp:AssemblyFrame;
  final joints:Array<String>;
  final limits:Array<{lower:Float,upper:Float}>;
  var q:Array<Float>;

  public function new() {
    arm=new CobotArm(Reach850);
    var assembly=new MachineAssembly();
    assembly.include("arm",arm,AssemblyFrames.translation(0,0,CabinetPlacementCell.TABLE_Z-20));
    var definition=assembly.definition();state=new AssemblyState(definition);
    joints=[for (i in 1...7) 'arm/j$i'];limits=[];
    for (id in joints) {
      var found=[for (j in definition.joints) if (j.id==id) j];
      if (found.length!=1 || found[0].limits==null || found[0].limits.lower==null || found[0].limits.upper==null)
        throw "Planning arm lost its authored joint limits";
      limits.push({lower:cast found[0].limits.lower,upper:cast found[0].limits.upper});
    }
    var screw=machinekit.standard.SocketHeadCapScrew.metric("M3",12);
    var driver=new machinekit.screwdriving.ArmScrewdrivingTool(machinekit.screwdriving.ScrewdriverBit.forSocketScrew(screw,45,4,0.03));
    driverMountTtcp=driver.build(arm.toolFlange).mountTFrame("tcp").raw();
    q=arm.ready();restore();
  }
  public function coordinates():Array<Float> return q.copy();
  /** Accept an already certified joint sample; validate the whole state first. */
  public function setCoordinates(next:Array<Float>):Void {
    if (next==null || next.length!=joints.length) throw "Planning arm needs its six joint coordinates";
    for (i in 0...next.length) if (!Math.isFinite(next[i]) || next[i]<limits[i].lower || next[i]>limits[i].upper)
      throw "Planning arm sample is outside its authored joint limits";
    q=next.copy();restore();
  }
  public function flange():AssemblyFrame return state.worldConnector("arm/toolFlange","face");
  public function solveFlange(target:AssemblyFrame):Bool {
    if (target==null) return false;
    for (v in [target.x,target.y,target.z,target.qx,target.qy,target.qz,target.qw])
      if (!Math.isFinite(v)) return false;
    if (Math.abs(target.qx*target.qx+target.qy*target.qy+target.qz*target.qz+target.qw*target.qw-1)>1e-6) return false;
    var solved:Null<Array<Float>>;
    try solved=ToolAxisReach.solveFrame(state,joints,limits,target,q,"arm/toolFlange","face")
    catch (error:Dynamic) {restore();throw error;}
    if (solved==null) {restore();return false;}
    q=solved;restore();return true;
  }
  public function solveDriverSocket(socket:AssemblyFrame):Bool
    return solveFlange(AssemblyFrames.compose(socket,AssemblyFrames.inverse(driverMountTtcp)));
  function restore():Void {for (i in 0...joints.length) state.setJoint(joints[i],q[i]);state.forwardKinematics();}
}
