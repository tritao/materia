import haxe.Int64;
import NativeKitSim;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import nativekit.sim.SimShape;
import nativekit.sim.SimSession;
import nativekit.sim.MotionType;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.JointLimits;
import robotkit.model.Sensor;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;
import robotkit.runtime.SimulationObjectFixture;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.tool.ScrewdriverContract;
import processkit.screwdriving.TighteningProgram;
import processkit.screwdriving.ChannelScrewdriverOutputs;
import processkit.simulation.SimulatedScrewdriver;

private class ProcessMember implements SimulationObjectFixture {
  final session:SimSession;
  final member:SimObject;
  public function new(session:SimSession,member:SimObject) {this.session=session;this.member=member;}
  public function threadedBody():nksim_body return member.nativeBody();
  public function retain(screw:SimObject,world:SimPose):Void
    session.holdObject(screw,member.nativeBody(),new SimPose(world.x-0.3,world.y,world.z-0.49,
      world.qx,world.qy,world.qz,world.qw));
  public function carries(screw:SimObject):Bool return session.objectCarrier(screw)==member.nativeBody();
}

/** Process feedback is explicitly modeled even when the native spindle cannot turn. */
class ProcessScrewTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function main():Void {
    for (mode in ["nominal","missing","damaged","angle","stripped","unseated"]) trial(mode);
    Sys.println("Clocked shared screwdriver: nominal attachment and five process faults passed.");
  }
  static function trial(mode:String):Void {
    var h=new SimulationHarness(0.001,1,SimulationSpace.MUJOCO),sim=h.simulation,session=h.space.session;
    try {
      var model=new RobotModel("process screwdriver");model.collisionApproximation=None;
      var base=model.addLink(new Link("base")),slide=model.addLink(new Link("slide")),rotor=model.addLink(new Link("rotor"));
      for (link in [base,slide,rotor]) {link.mass=0.1;link.inertiaTensor=[0.001,0,0,0,0.001,0,0,0,0.001];}
      var feed=model.addJoint(new Joint("feed",Prismatic,base,slide));
      feed.axis=[0,0,-1];feed.limits=new JointLimits(-0.02,0,0.1,40,100);feed.limits.overtravel=0.0011;
      var spindle=model.addJoint(new Joint("spindle",Revolute,slide,rotor));
      // No native drive effort: a passing cycle cannot have used measured shaft rotation.
      spindle.axis=[0,0,-1];spindle.limits=new JointLimits(-100,100,10,0,100);
      model.addSensor(new Sensor("driver","tool_screwdriver",0));
      var blueprint=RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile());
      blueprint.addTool(new robotkit.tool.ScrewdriverChannels("start","reverse","program","vacuum"));
      blueprint.processModelJoints.push(0);blueprint.processModelJoints.push(1);
      var runtime=sim.addRobotAtPose(blueprint,[0.3,0,0.5],[0,0,0,1]);
      var member=session.createObject(Static,SimShape.box(0.001,0.001,0.001),new SimPose(0.3,0,0.49));
      var screw=session.createObject(Dynamic,SimShape.sphere(0.0005),new SimPose(0.3,0,0.5),0.001);
      var fixture=new ProcessMember(session,member);
      var channels={start:"start",direction:"reverse",program:"program",vacuum:"vacuum"};
      var driver=new SimulatedScrewdriver(sim,runtime,0,2,0,1,[0,0,0],[0,0,-1],channels,"driver",20,10,0.03,2,1,
        model.turningInertia(spindle),model.turningInertia(feed));
      var program=new TighteningProgram({runDownSpeed:2,finalSpeed:1,targetTorque:0.02,
        targetTorqueSource:"simulation-reference:clocked-process",minimumAngle:0,maximumAngle:mode=="angle" ? 0.01 : 1,
        runDownTorqueLimit:0.005,finalTorqueLimit:0.025,maximumRunDownAngle:3,
        minimumStroke:mode=="unseated" ? 1 : 0,maximumStroke:20});
      var setup:processkit.simulation.SimulatedScrewdriver.ScrewdriverSetup={program:program,
        joint:{leadMm:1,runDownMm:0.05,leadInMm:0.5,maximumAxisAngle:0.1,springRate:2,
          prevailingTorque:0.001,stiffnessNmPerRad:1,stripTorque:mode=="stripped" ? 0.01 : 1},
        screw:mode=="missing" ? null : screw,hand:1,fixture:fixture,processClocked:true,
        connection:{fastening:"process-screw",member:"support",face:"thread"},
        work:() -> ({head:new SimPose(0.3,0,0.5,1,0,0,0),screwPose:new SimPose(0.3,0,0.5),
          engagementPoint:[0.3,0,0.5],hole:[0.3,0,0.5],direction:[0,0,-1],damagedLeadIn:mode=="damaged"})};
      setup.physicalThread=true;
      var refused=false;try driver.configure(1,setup) catch (_:Dynamic) refused=true;
      check(refused,"Conflicting process and physical fidelities must be refused");setup.physicalThread=false;
      driver.configure(1,setup);sim.addStepObserver(driver);
      var outputs=new ChannelScrewdriverOutputs(runtime,channels);outputs.selectProgram(1);outputs.vacuum(true);
      var tick=0;
      function step():Void {driver.prepareCarriage();h.step(Int64.ofInt(tick++)*Int64.ofInt(1000000));}
      step();step();outputs.start(true);
      for (_ in 0...5000) {step();if (driver.reading().result!=ScrewdriverContract.NONE) break;}
      var reading=driver.reading();
      var expected=switch mode {case "nominal":ScrewdriverContract.OK;case "missing":ScrewdriverContract.NO_SCREW;
        case "damaged":ScrewdriverContract.CROSS_THREAD;case "angle":ScrewdriverContract.ANGLE_OUT_OF_WINDOW;
        case "stripped":ScrewdriverContract.STRIPPED;case _:ScrewdriverContract.NO_START;};
      check(reading.result==expected,'Process $mode returned ${reading.result}, expected $expected');
      check(!driver.physicalThreadAttached(),"Planning process cannot create a physical helix");
      outputs.start(false);step();check(driver.reading().speed==0,"Modeled stop must be immediate on the session clock");
      outputs.vacuum(false);step();
      if (mode=="nominal") {
        check(fixture.carries(screw) && driver.carried()==null,"Successful release must attach the actual screw to its named support");
        check(Math.abs(runtime.snapshot().q.get(1))<1e-9 && reading.angle>0.1,"Process angle must be independent of the unpowered physical spindle");
      }
      h.dispose();
    } catch (error:Dynamic) {h.dispose();throw error;}
  }
}
