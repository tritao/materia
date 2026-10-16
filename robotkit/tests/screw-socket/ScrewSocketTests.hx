import haxe.Int64;
import nativekit.sim.MotionType;
import nativekit.sim.SimShape;
import nativekit.sim.SimPose;
import nativekit.sim.SimInertialProperties;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.JointLimits;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.Simulation;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;

/** Haxe/native ownership and measured-pose integration. The native helix test
 * separately qualifies reduced clamp retention; this has no cabinet seat.
 */
class ScrewSocketTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void,message:String):Void {
    var rejected=false;try action() catch (_:Dynamic) rejected=true;check(rejected,message);
  }
  public static function main():Void {
    var model=new RobotModel("socket-interop");
    var base=model.addLink(new Link("base")),rotor=model.addLink(new Link("rotor"));
    for (link in [base,rotor]) link.inertiaTensor=[0.01,0,0,0,0.01,0,0,0,0.01];
    var axis=model.addJoint(new Joint("spindle",Revolute,base,rotor));
    axis.limits=new JointLimits(-100,100,5,1,10);
    var blueprint=RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile());
    blueprint.processModelJoints.push(0);
    var h=new SimulationHarness(0.001,8,SimulationSpace.MUJOCO,{noSlipIterations:8,noSlipTolerance:1e-12});
    var sim=h.simulation,session=h.space.session,other=Simulation.inSession(session);
    try {
      var runtime=sim.addRobot(blueprint);
      var member=h.spawnBox([0.3,0,0.5],[0.005,0.005,0.005]);
      var screw=session.createObject(Dynamic,SimShape.box(0.005,0.005,0.005),new SimPose(0.3,0,0.6),0.01,
        null,null,SimInertialProperties.box(0.01,0.005,0.005,0.005));
      var thread=sim.createObjectScrewJoint(0,0,session.objectBody(member),screw,[0.3,0,0.6],[0,0,1],
        0.001,-100,100,1,1e7,1,1,{prevailingTorqueNm:0.00001,effectiveRadiusM:0.0003});
      rejects(() -> other.releaseObjectScrewSocket(thread),"Another simulation cannot release this socket");
      var tick=0;
      function advance(count:Int,speed:Float):Void {
        for (_ in 0...count) {
          sim.driveProcessJointVelocity(0,0,speed,0.5);
          h.step(Int64.ofInt(tick++)*Int64.ofInt(1000000));
        }
      }
      var initial=sim.objectPose(screw).z;
      advance(1000,1);
      var driven=sim.objectPose(screw).z,angle=runtime.snapshot().q.get(0);
      check(driven-initial>0.0001 && Math.abs(driven-initial-angle*0.001/(2*Math.PI))<2e-6,
        "The Haxe friction descriptor must produce the actual helical screw advance");
      advance(400,0);
      check(Math.abs(runtime.snapshot().dq.get(0))<1e-5,"The spindle must reach measured rest before release");
      rejects(() -> sim.releaseObjectScrewSocket(thread),"A hosted world must refuse a topology edit");
      h.stop();var before=sim.objectPose(screw).z;
      sim.releaseObjectScrewSocket(thread);
      check(Math.abs(sim.objectPose(screw).z-before)<1e-8,"Socket release must preserve the screw's pose");
      var shaft=runtime.snapshot().q.get(0);
      advance(1000,1);
      check(runtime.snapshot().q.get(0)-shaft>0.8 && Math.abs(sim.objectPose(screw).z-before)<2e-6,
        "A released spindle must turn without advancing the retained screw");
      sim.unpowerProcessJoint(0,0);shaft=runtime.snapshot().q.get(0);
      for (_ in 0...200) h.step(Int64.ofInt(tick++)*Int64.ofInt(1000000));
      check(Math.abs(runtime.snapshot().effort.get(0))<1e-12 && runtime.snapshot().dq.get(0)>0.95 &&
        runtime.snapshot().q.get(0)-shaft>0.15,"Unpowered must mean zero effort, not a hidden velocity brake");
      rejects(() -> other.engageObjectScrewSocket(thread),"Another simulation cannot re-engage this socket");
      h.stop();before=sim.objectPose(screw).z;
      sim.engageObjectScrewSocket(thread);
      check(Math.abs(sim.objectPose(screw).z-before)<1e-8,"Re-engagement must capture current angles without snapping");
      advance(500,1);
      check(sim.objectPose(screw).z-before>0.00005,"The re-engaged socket must transmit spindle rotation again");
      h.stop();sim.destroyObjectJoint(thread);
      rejects(() -> sim.releaseObjectScrewSocket(thread),"A destroyed thread must lose its socket ownership");
      other.dispose();h.dispose();
    } catch (error:Dynamic) {other.dispose();h.dispose();throw error;}
    ScrewClampTests.run();
    Sys.println("Screw socket Haxe/native integration: physical advance, owned release and measured-angle re-engagement passed.");
  }
}
