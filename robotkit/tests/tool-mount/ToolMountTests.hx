import nativekit.sim.SimPose;
import nativekit.sim.SimShape;
import nativekit.sim.MotionType;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.JointLimits;
import robotkit.model.CollisionApproximation;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;
import robotkit.runtime.ArticulatedToolMount;
import robotkit.runtime.ArticulatedToolMount.ToolMountParent;
import robotkit.runtime.ArticulatedToolMount.ToolMountLimits;
import robotkit.spatial.Quat;

/** Real articulated tools, docks and fixed joints; no reset or pose placement
 * during the exchange. This does not qualify a changer latch or mission.
 */
class ToolMountTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void,message:String):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;check(refused,message);
  }
  static function model(name:String,tool:Bool):RobotModel {
    var m=new RobotModel(name);m.floatingBase=tool;m.collisionApproximation=None;
    function link(name:String):Link {
      var result=m.addLink(new Link(name));result.mass=0.05;
      result.inertiaTensor=[0.0001,0,0,0,0.0001,0,0,0,0.0001];return result;
    }
    var base=link("base"),moving=link("moving");
    var first=m.addJoint(new Joint(tool ? "spindle" : "travel",tool ? Revolute : Prismatic,base,moving));
    first.axis=tool ? [0,0,1] : [1,0,0];first.limits=new JointLimits(-1,1,0.5,100,5);
    if (!tool) {
      var wrist=link("wrist");
      var turn=m.addJoint(new Joint("turn",Revolute,moving,wrist));
      turn.axis=[0,0,1];turn.limits=new JointLimits(-1,1,0.5,10,5);
    }
    return m;
  }
  static function main():Void {
    var args=Sys.args();
    if (args.length>1 || (args.length==1 && args[0]!="--mujoco"))
      throw "Usage: tool-mount [--mujoco]";
    trial(args.length==0 ? SimulationSpace.DETERMINISTIC : SimulationSpace.MUJOCO);
  }
  static function trial(backend:Int):Void {
    var h=new SimulationHarness(0.001,8,backend),sim=h.simulation,session=h.space.session;
    try {
      var profile=new robotkit.profile.RobotProfile();
      var arm=sim.addRobotAtPose(RobotRuntimeCompiler.compile(model("arm",false),profile),[0.2,0,0.5],[0,0,0,1]);
      var a=sim.addRobotAtPose(RobotRuntimeCompiler.compile(model("tool-a",true),profile),[0.2,0,0.5],[0,0,0,1]);
      var b=sim.addRobotAtPose(RobotRuntimeCompiler.compile(model("tool-b",true),profile),[0.35,0,0.5],[0,0,0,1]);
      var dockA=session.createObject(Static,SimShape.box(0.01,0.01,0.01),new SimPose(0.2,0,0.48));
      var dockB=session.createObject(Static,SimShape.box(0.01,0.01,0.01),new SimPose(0.35,0,0.48));
      var twisted=session.createObject(Static,SimShape.box(0.01,0.01,0.01),
        new SimPose(0.2,0,0.48,0,0,Math.sin(0.1),Math.cos(0.1)));
      var limits=new ToolMountLimits(0.0002,0.001,0.002,0.01);
      var master=RobotLink(0,2,new SimPose(0,0,0.02));
      var firstDock=Dock(dockA,new SimPose(0,0,0.04)),secondDock=Dock(dockB,new SimPose(0,0,0.04));
      var mountA=new ArticulatedToolMount(sim,1,0,new SimPose(0,0,0.02),limits);
      var mountB=new ArticulatedToolMount(sim,2,0,new SimPose(0,0,0.02),limits);
      var sequence=1;
      function advance(count:Int):Void for (_ in 0...count) h.step();
      function position(robot:Int):SimPose {
        var frame=sim.captureFrame();try {
          var result=frame.bodyState(sim.linkBody(robot,0)).pose;frame.dispose();return result;
        } catch (error:Dynamic) {frame.dispose();throw error;}
      }
      function same(before:SimPose,after:SimPose,message:String):Void {
        var distance=Math.sqrt(Math.pow(before.x-after.x,2)+Math.pow(before.y-after.y,2)+Math.pow(before.z-after.z,2));
        var angle=new Quat(before.qx,before.qy,before.qz,before.qw).angularDistance(new Quat(after.qx,after.qy,after.qz,after.qw));
        check(distance<1e-9 && angle<1e-7,message);
      }
      function transfer(mount:ArticulatedToolMount,robot:Int,parent:ToolMountParent):Void {
        var before=position(robot),time=sim.simulationTime();
        try mount.transfer(parent) catch (error:Dynamic)
          throw 'Backend $backend tool $robot transfer at $time seconds: $error';
        same(before,position(robot),"Mount transfer must preserve the measured tool pose");
        check(time==sim.simulationTime(),"Mount transfer must preserve the shared clock");
      }
      arm.submitPositions([0,0],sequence++);a.submitPosition(0,0,sequence++);b.submitPosition(0,0,sequence++);
      transfer(mountA,1,master);transfer(mountB,2,secondDock);
      rejects(() -> mountA.transfer(secondDock),"A distant dock must be refused before removing the old mount");
      rejects(() -> mountA.transfer(Dock(twisted,new SimPose(0,0,0.04))),"A rotated mating frame must be refused");
      check(mountA.parent==master,"A refused dock must preserve the current owner");
      transfer(mountA,1,firstDock);
      // Same tool's other link is geometrically coincident but a forbidden
      // native parent. The destination fails only after the old mount is removed.
      var before=position(1),time=sim.simulationTime();
      rejects(() -> mountA.transfer(RobotLink(1,1,new SimPose(0,0,0.02))),"Native mount failure must propagate");
      check(mountA.parent==firstDock,"Native failure must restore the previous dock mount");
      same(before,position(1),"Rollback must not place or reset the tool");
      check(sim.simulationTime()==time,"Rollback must not advance the shared clock");
      a.submitPosition(0,0.4,sequence++);b.submitPosition(0,0.3,sequence++);
      arm.submitPositions([0.15,0],sequence++);advance(1500);
      check(Math.abs(a.snapshot().q.get(0)-0.4)<0.002 && Math.abs(b.snapshot().q.get(0)-0.3)<0.002,
        "Docked tools must keep their internal articulated drives");
      check(Math.abs(position(1).x-0.2)<0.0001,"Outgoing tool stays at its dock while the arm travels");
      // Detect an actual rotating approach with acceptable pose but excessive
      // angular speed, using BodyState's measured world angular velocity.
      arm.submitTargets([robotkit.core.JointTarget.position(0,0.15),robotkit.core.JointTarget.velocity(1,0.02)],sequence++);
      var turning=false;
      for (_ in 0...100) {
        advance(1);var reading=mountB.observe(master);
        if (reading.positionErrorM<limits.positionM && reading.angleErrorRad<limits.angleRad &&
            reading.relativeLinearSpeedMps<limits.relativeLinearSpeedMps &&
            reading.relativeAngularSpeedRadps>limits.relativeAngularSpeedRadps) {turning=true;break;}
      }
      check(turning,"Fixture must produce a measured angular-speed-only refusal");
      rejects(() -> mountB.transfer(master),"Moving mating frames must not latch");
      check(mountB.parent==secondDock,"Motion refusal must leave the tool parked");
      arm.submitPositions([0.15,0],sequence++);advance(1500);
      transfer(mountB,2,master);
      arm.submitPositions([0.05,0],sequence++);b.submitPosition(0,0.7,sequence++);advance(1500);
      check(Math.abs(position(2).x-0.25)<0.0002,"Incoming articulated tool follows the real robot mount");
      check(Math.abs(position(1).x-0.2)<0.0001,"Parked outgoing tool must not follow the robot");
      check(Math.abs(b.snapshot().q.get(0)-0.7)<0.002,"Mounted tool retains its independent spindle drive");
      arm.submitPositions([0.15,0],sequence++);advance(1500);transfer(mountB,2,secondDock);
      arm.submitPositions([0,0],sequence++);advance(1500);transfer(mountA,1,master);
      check(Math.abs(position(2).x-0.35)<0.0001,"Returning the incoming tool must retain its dock pose");
      var finalTime=sim.simulationTime();check(finalTime>7.0,"Two-tool exchange must run continuously without reset");
      mountA.dispose();mountB.dispose();h.dispose();
      Sys.println(haxe.Json.stringify({backend:backend,scope:"Mechanical articulated tool transfer; no latch or mission qualification",
        timeSeconds:finalTime,roundTrip:true,rollback:true,angularMotionRefused:true}));
    } catch (error:Dynamic) {h.dispose();throw error;}
  }
}
