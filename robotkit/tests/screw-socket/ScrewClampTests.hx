import haxe.Int64;
import nativekit.sim.MotionType;
import nativekit.sim.SimShape;
import nativekit.sim.SimPose;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimContactSurface;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.JointLimits;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;

/** Reduced physical joint through the public SDK. No vacuum, body hold or
 * process-model torque participates in retention. This is not a cabinet joint.
 */
class ScrewClampTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function run():Void {
    for (hand in [1.0,-1.0]) for (loaded in [false,true]) trial(hand,loaded);
  }
  static function trial(hand:Float,loaded:Bool):Void {
    var model=new RobotModel("clamp-interop");
    var base=model.addLink(new Link("base")),rotor=model.addLink(new Link("rotor"));
    // Explicit reference spindle inertia. Its mass-normalized velocity servo
    // must develop the authored ceiling against friction; the ceiling alone
    // does not command that torque.
    for (link in [base,rotor]) link.inertiaTensor=[0.00006,0,0,0,0.00006,0,0,0,0.00006];
    var axis=model.addJoint(new Joint("spindle",Revolute,base,rotor));
    axis.axis=[0,0,-1];axis.limits=new JointLimits(-100,100,10,0.02,100);
    var blueprint=RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile());
    blueprint.processModelJoints.push(0);
    var h=new SimulationHarness(0.001,8,SimulationSpace.MUJOCO,{noSlipIterations:8,noSlipTolerance:1e-12});
    var sim=h.simulation,session=h.space.session;
    try {
      var runtime=sim.addRobot(blueprint);
      var surface=new SimContactSurface(null,1,0.001,1);
      var seat=session.createObject(Static,SimShape.box(0.02,0.02,0.002),new SimPose(0.3,0,0.498),0,null,surface);
      var member=h.spawnBox([0.3,0,0.49],[0.001,0.001,0.001]);
      var inertia=new SimInertialProperties([0,0,0],[1e-6,0,0,0,1e-6,0,0,0,1e-6]);
      var screw=session.createObject(Dynamic,SimShape.cylinder(0.005,0.002),new SimPose(0.3,0,0.50105),0.01,null,surface,inertia);
      var screwBody=session.objectBody(screw),seatBody=session.objectBody(seat);
      var thread=sim.createObjectScrewJoint(0,0,session.objectBody(member),screw,[0.3,0,0.50105],[0,0,-1],
        hand*0.001,-100,100,1,1e7,1,0.1*0.00006/Math.pow(0.001/(2*Math.PI),2),
        {prevailingTorqueNm:0.001,effectiveRadiusM:loaded ? 0.0003 : 0});
      var tick=0;
      function advance(count:Int):Void {
        for (_ in 0...count) h.step(Int64.ofInt(tick++)*Int64.ofInt(1000000));
      }
      function clamp():Float {
        var frame=sim.captureFrame();
        try {
          check(frame.contactWrenchesAvailable(),"Physical clamp requires actual contact-wrench support");
          var force=0.0;
          for (i in 0...frame.contactCount()) {
            var contact=frame.contactAt(i);
            if (!contact.active || !((contact.bodyA==screwBody && contact.bodyB==seatBody) ||
                (contact.bodyB==screwBody && contact.bodyA==seatBody))) continue;
            var wrench=contact.wrenchOn(screwBody);
            if (wrench==null) throw "Head/seat load unavailable";
            force+=wrench.forceZ;
          }
          frame.dispose();return force;
        } catch (error:Dynamic) {frame.dispose();throw error;}
      }
      sim.driveProcessJointVelocity(0,0,hand*8,0.02);advance(1600);
      var driven=clamp();
      Sys.println('SDK clamp hand=$hand loaded=$loaded driven=$driven N');
      check(driven>10 && driven<250,"The driven SDK screw must develop a bounded measured clamp");
      sim.unpowerProcessJoint(0,0);advance(800);
      var retained=clamp();
      var elasticLoad=1e7*Math.abs(hand*0.001/(2*Math.PI)*runtime.snapshot().q.get(0)-
        (0.50105-sim.objectPose(screw).z));
      check(Math.abs(runtime.snapshot().effort.get(0))<1e-12,"Retention must have zero applied spindle effort");
      if (loaded) {
        check(retained>0.75*driven,"Load-dependent friction must retain measured clamp after unpowering");
        check(Math.abs(retained-elasticLoad)<0.01*retained,
          "Contact clamp must agree with independently computed elastic thread load");
        check(Math.abs(runtime.snapshot().dq.get(0))<0.01,"Retained screw must reach measured angular rest");
      } else check(retained<0.25*driven,"Constant-friction control must unload, exposing a hidden hold");
      h.stop();var before=sim.objectPose(screw).z;
      sim.releaseObjectScrewSocket(thread);
      check(Math.abs(sim.objectPose(screw).z-before)<1e-8,"Loaded socket release must preserve screw pose");
      advance(800);var released=clamp();
      if (loaded) check(released>0.75*driven,"Clamp must survive actual socket disconnection");
      else check(released<0.25*driven,"Disconnected control must remain unloaded");
      var shaft=runtime.snapshot().q.get(0),installed=sim.objectPose(screw).z;
      sim.driveProcessJointVelocity(0,0,hand*8,0.02);advance(400);
      check(hand*(runtime.snapshot().q.get(0)-shaft)>0.5,"Disconnected spindle must rotate freely");
      if (loaded) check(clamp()>0.75*driven && Math.abs(sim.objectPose(screw).z-installed)<1e-6,
        "Free spindle rotation must not disturb the installed screw or its clamp");
      var frame=sim.captureFrame();
      var axialSpeed=frame.bodyState(screwBody).linearVelocityZ;frame.dispose();
      if (loaded) check(Math.abs(axialSpeed)<1e-6,"Disconnected retained screw must reach measured axial rest");
      Sys.println('  unpowered=$retained N disconnected=$released N; measured effort/rest and free spindle checked');
      h.stop();sim.destroyObjectJoint(thread);h.dispose();
    } catch (error:Dynamic) {h.dispose();throw error;}
  }
}
