import haxe.Int64;
import NativeKitSim;
import nativekit.sim.*;
import robotkit.model.RobotModel;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.JointLimits;
import robotkit.model.Sensor;
import robotkit.runtime.*;
import robotkit.spatial.*;
import robotkit.tool.ScrewdriverContract;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningEvidence;
import processkit.screwdriving.*;
import processkit.simulation.SimulatedScrewdriver;

/** A fixture cannot retain a body: any model/kinematic fallback fails this test. */
private class PhysicalMember implements SimulationObjectFixture {
  final body:nksim_body;
  public function new(body:nksim_body) this.body=body;
  public function threadedBody():nksim_body return body;
  public function retain(screw:SimObject,pose:SimPose):Void throw "Physical tightening must not impose a fixture hold";
  public function retainRigid(screw:SimObject):Void throw "Physical tightening must not impose a fixture hold";
  public function releaseRigid(screw:SimObject):Void throw "Physical fixture has no retained body";
  public function carries(screw:SimObject):Bool return false;
}

class PhysicalScrewTests {
  static var directory:String;
  static var armatureCheck=false;
  static var reports:Array<Dynamic> = [];
  static var contactDiagnostic:Bool = false;
  static var physicsSubsteps:Int = 8;
  static function rejects(action:Void->Void):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;
    check(refused,"An unqualified physical setup must be refused before execution");
  }
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function main():Void {
    var args=Sys.args();
    armatureCheck=args.length==1 && args[0]=="--armature-check";
    if (armatureCheck) args=[];
    if (args.length>3 || (args.length>=2 && args[1]!="applied-contact-diagnostic"))
      throw "Usage: physical-screw [directory [applied-contact-diagnostic [physics-substeps]]]";
    directory=args.length==0 ? "build/evidence" : args[0];
    contactDiagnostic=args.length>=2;
    if (args.length==3) {
      var parsed=Std.parseInt(args[2]);
      if (parsed==null) throw "Physics substeps must be an integer";
      if (parsed<1 || parsed>256 || Std.string(parsed)!=args[2]) throw "Physics substeps must be 1..256";
      physicsSubsteps=parsed;
    }
    if (!armatureCheck) sys.FileSystem.createDirectory(directory);
    if (!armatureCheck) for (name in ["right-control","right-retained","left-control","left-retained","summary"])
      for (suffix in [".json","-drive-diagnostic.json"])
        if (sys.FileSystem.exists(directory+"/"+name+suffix)) sys.FileSystem.deleteFile(directory+"/"+name+suffix);
    for (hand in [1.0,-1.0]) for (loaded in [false,true]) trial(hand,loaded);
    if (!armatureCheck) sys.io.File.saveContent(directory+"/summary.json",haxe.Json.stringify({version:1,cases:reports},null,"\t")+"\n");
  }
  static function trial(hand:Float,loaded:Bool):Void {
    var h=new SimulationHarness(0.001,physicsSubsteps,SimulationSpace.MUJOCO,{noSlipIterations:8,noSlipTolerance:1e-12,contactWindows:contactDiagnostic});
    var sim=h.simulation,session=h.space.session;
    try {
      var model=new RobotModel("shared physical screwdriver");
      model.collisionApproximation=robotkit.model.CollisionApproximation.None;
      var base=model.addLink(new Link("base")),arm=model.addLink(new Link("arm"));
      var slide=model.addLink(new Link("slide")),rotor=model.addLink(new Link("rotor"));
      for (link in [base,arm,slide,rotor]) link.inertiaTensor=[0.00006,0,0,0,0.00006,0,0,0,0.00006];
      var lift=model.addJoint(new Joint("lift",Prismatic,base,arm));
      lift.axis=[0,0,1];lift.limits=new JointLimits(-0.1,0.1,0.1,100,1);
      var feed=model.addJoint(new Joint("feed",Prismatic,arm,slide));
      feed.axis=[0,0,-1];feed.limits=new JointLimits(-0.02,0,0.1,40,100);
      // Match the existing screwdriver fixture's compliant extended end stop.
      feed.limits.overtravel=0.0011;
      var spindle=model.addJoint(new Joint("spindle",Revolute,slide,rotor));
      // Reference RE25 rotor reflected through an assumed 20:1 gearbox.
      // Explicit diagnostic only; no change to the normal physical qualification.
      if (armatureCheck) spindle.armature=0.00042;
      spindle.axis=[0,0,-1];spindle.limits=new JointLimits(-100,100,10,0.03,100);
      var sensor=model.addSensor(new Sensor("driver","tool_screwdriver",0));
      var blueprint=RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile());
      blueprint.addTool(new robotkit.tool.ScrewdriverChannels("start","reverse","program","vacuum"));
      blueprint.processModelJoints.push(1);blueprint.processModelJoints.push(2);
      var runtime=sim.addRobotAtPose(blueprint,[0.3,0,0.50085],[0,0,0,1]);
      runtime.submitPosition(0,0,1);
      var surface=new SimContactSurface(null,1,0.001,1);
      var seat=session.createObject(Static,SimShape.box(0.02,0.02,0.002),new SimPose(0.3,0,0.498),0,null,surface);
      var member=h.spawnBox([0.3,0,0.49],[0.001,0.001,0.001]);
      var screw=session.createObject(Dynamic,SimShape.cylinder(0.005,0.002),new SimPose(0.3,0,0.50105),0.01,null,surface,
        new SimInertialProperties([0,0,0],[1e-6,0,0,0,1e-6,0,0,0,1e-6]));
      var channels:processkit.screwdriving.ScrewdriverProcessDevice.ScrewdriverChannelNames =
        {start:"start",direction:"reverse",program:"program",vacuum:"vacuum"};
      var driver=new SimulatedScrewdriver(sim,runtime,0,3,1,2,[0,0,0],[0,0,-1],channels,"driver",20,10,0.03,2,1,
        model.turningInertia(spindle),model.turningInertia(feed));
      var policy=new FasteningPolicy({pitchM:0.001,advanceM:0.00005,depthToleranceM:0.00002,leadToleranceM:0.00003,
        driveSpeedRadps:1,targetTorqueNm:0.02,torqueToleranceNm:0.002,maximumTorqueNm:0.03,maximumRundownTorqueNm:0.008,
        minimumClampN:30,maximumClampN:250,stableSeconds:0.1,timeoutSeconds:10,maximumSampleAgeSeconds:0.02,
        restAngularSpeedRadps:0.01,restAxialSpeedMps:1e-6,reverseToleranceRad:0.02});
      var program=new TighteningProgram({runDownSpeed:1,finalSpeed:1,targetTorque:0.02,targetTorqueSource:"simulation-reference:shared-physical-thread",
        minimumAngle:0,maximumAngle:10,runDownTorqueLimit:0.005,finalTorqueLimit:0.025,maximumRunDownAngle:20,
        minimumStroke:0,maximumStroke:20});
      var fixture=new PhysicalMember(session.objectBody(member));
      var head=new SimPose(0.3,0,0.50105,1,0,0,0),body=new SimPose(0.3,0,0.50105);
      var setup:processkit.simulation.SimulatedScrewdriver.ScrewdriverSetup = {program:program,joint:{leadMm:1,runDownMm:0.05,leadInMm:0.5,maximumAxisAngle:0.1,
        springRate:2,prevailingTorque:0.001,stiffnessNmPerRad:1,stripTorque:1},screw:screw,hand:hand,
        fixture:fixture,connection:{fastening:"reference-joint",member:"threaded-member",face:"thread"},
        physicalThread:true,threadLeadMm:1,physicalThreadMaxForceN:250,physicalThreadStiffnessNPerM:1e7,
        physicalTightening:{fastenerId:"reference-screw",policy:policy,clampedBody:session.objectBody(seat),effectiveFrictionRadiusM:loaded ? 0.0003 : 0,spindleVelocityDampingNmPerRadps:0.03},
        work:() -> ({head:head,screwPose:body,engagementPoint:[0.3,0,0.50105],hole:[0.3,0,0.50105],
          direction:[0,0,-1],damagedLeadIn:false})};
      var physical:processkit.simulation.PhysicalScrewTightening.PhysicalTighteningSettings = cast setup.physicalTightening;
      physical.spindleVelocityDampingNmPerRadps=0;rejects(() -> {var ignored=driver.configure(1,setup);});
      physical.spindleVelocityDampingNmPerRadps=0.03;
      setup.threadLeadMm=0.5;rejects(() -> {var ignored=driver.configure(1,setup);});setup.threadLeadMm=1;
      setup.retightening=true;rejects(() -> {var ignored=driver.configure(1,setup);});setup.retightening=false;
      var clampedBody=physical.clampedBody;physical.clampedBody=fixture.threadedBody();
      rejects(() -> {var ignored=driver.configure(1,setup);});physical.clampedBody=clampedBody;
      driver.configure(1,setup);
      var driverObserver=sim.addStepObserver(driver);
      var outputs=new ChannelScrewdriverOutputs(runtime,channels);outputs.selectProgram(1);outputs.vacuum(true);
      var tick=0;
      var contactTrace:Array<Dynamic> = [];
      function step():Void {
        driver.prepareCarriage();h.step(Int64.ofInt(tick++)*Int64.ofInt(1000000));
        if (contactDiagnostic) {
          var frame=sim.captureFrame();
          try {
            var observed=driver.physicalObservation(),reading=driver.reading();
            var window=frame.contactWindowOn(session.objectBody(screw),session.objectBody(seat));
            var mean=window==null ? null : window.meanWrenchOn(session.objectBody(screw));
            contactTrace.push({timeSeconds:frame.simulationTime(),phase:reading.phase,result:reading.result,
              evaluatedClampN:observed==null ? null : observed.clampForceN,
              appliedMeanClampN:mean==null ? null : Math.max(0,mean.forceZ),
              appliedPeakPairLoadN:window==null ? null : window.peakPairLoadN,
              windowStart:window==null ? null : window.startTimeSeconds,windowEnd:window==null ? null : window.endTimeSeconds,
              windowSubsteps:window==null ? null : window.substepCount,
              screwSpeed:observed==null ? null : observed.angularSpeedRadps,
              advanceM:observed==null ? null : observed.advanceM,
              axialSpeed:observed==null ? null : observed.axialSpeedMps,reportedTorqueNm:reading.torqueNm,
              spindleSpeed:runtime.snapshot().dq.get(2)});
            frame.dispose();
          } catch (error:Dynamic) {frame.dispose();throw error;}
        }
      }
      check(driver.physicalWithdrawalAcquisition()==null,"An unstarted tool must not publish withdrawal measurements");
      check(!driver.physicalDriveStarted("reference-screw"),"An unstarted owner has no drive-start event");
      check(!driver.physicalStopAcknowledged("reference-screw"),"An unstarted tool has no identified physical stop acknowledgement");
      step();check(driver.carried()==screw,"The existing tool owner must pick the identified screw");
      step();
      check(driver.physicalWithdrawalAcquisition()!=null && !driver.physicalDriveStarted("reference-screw") && driver.physicalStart()==null,
        "An attached thread must expose pre-drive frames independently of the measured drive-start event");
      outputs.start(true);
      for (_ in 0...12000) {
        if (driver.reading().result!=ScrewdriverContract.NONE) break;
        step();
      }
      var reading=driver.reading(),observation=driver.physicalObservation();
      check(driver.physicalDriveStarted("reference-screw") && !driver.physicalDriveStarted("reference-joint"),
        "Drive-start event must identify the actual supplied screw independently of its result");
      if (observation==null) throw "Shared physical cycle produced no joint observation";
      Sys.println('Shared physical hand=$hand loaded=$loaded reading=${haxe.Json.stringify(reading)} failure=${driver.physicalFailure()} observation=${haxe.Json.stringify(observation)}');
      var acquisitions=driver.physicalEvidence("reference-screw"),startBinding=driver.physicalStart();
      if (!armatureCheck && (contactDiagnostic || (loaded && reading.result!=ScrewdriverContract.OK))) {
        var name=(hand>0 ? "right" : "left")+(loaded ? "-retained" : "-control");
        sys.io.File.saveContent(directory+"/"+name+"-drive-diagnostic.json",haxe.Json.stringify({version:1,
          scope:"Diagnostic applied contact intervals versus final-state evaluated contact; acceptance gates unchanged",
          hand:hand,loaded:loaded,contactWindows:contactDiagnostic,physicsSubsteps:physicsSubsteps,reading:reading,observation:observation,
          failure:driver.physicalFailure(),rejectingAcquisition:driver.physicalFailureAcquisition(),
          acquisitions:acquisitions,contactTrace:contactTrace},null,"\t")+"\n");
      }
      if (startBinding==null || acquisitions.length==0) throw "Shared physical cycle lost its measured start binding";
      var resolvedPolicy=processkit.screwdriving.ScrewStartBinding.policy(policy,0.0005,startBinding,acquisitions[0]);
      check(resolvedPolicy.targetTorqueNm==policy.targetTorqueNm && resolvedPolicy.minimumClampN==policy.minimumClampN &&
        resolvedPolicy.maximumClampN==policy.maximumClampN && resolvedPolicy.depthToleranceM==policy.depthToleranceM &&
        resolvedPolicy.leadToleranceM==policy.leadToleranceM,"Start binding cannot weaken authored force, torque or geometry limits");
      var wrongStart=processkit.screwdriving.ScrewStartBinding.copy(startBinding);
      wrongStart.fastenerId="reference-joint";
      rejects(() -> {var ignored=processkit.screwdriving.ScrewStartBinding.policy(policy,0.0005,wrongStart,acquisitions[0]);});
      wrongStart=processkit.screwdriving.ScrewStartBinding.copy(startBinding);wrongStart.seatHeadMember[2]+=0.001;
      rejects(() -> {var ignored=processkit.screwdriving.ScrewStartBinding.policy(policy,0.0005,wrongStart,acquisitions[0]);});
      wrongStart=processkit.screwdriving.ScrewStartBinding.copy(startBinding);wrongStart.startHeadMember[2]+=0.001;
      rejects(() -> {var ignored=processkit.screwdriving.ScrewStartBinding.policy(policy,0.0005,wrongStart,acquisitions[0]);});
      var withdrawalAcquisitions:Array<robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition> = [];
      if (!loaded) {
        check(reading.result!=ScrewdriverContract.OK && observation!=null && observation.driveStopped &&
          (driver.physicalFailure()=="Fastening clamp lost after drive stop" ||
           driver.physicalFailure()=="Fastening unexpected reversal"),
          "Unloading/reversal after unpowering cannot report successful physical tightening");
        var rejected=driver.physicalFailureAcquisition();
        if (rejected==null) throw "A physical observation refusal must preserve its rejecting acquisition";
        var rejectedSequence=rejected.sequence,rejectedAngle=rejected.observation.angleRad;
        rejected.observation.angleRad=999;
        for (_ in 0...2000) step();
        var preserved=driver.physicalFailureAcquisition();
        check(preserved!=null && preserved.sequence==rejectedSequence && preserved.observation.angleRad==rejectedAngle,
          "Failure evidence must remain detached and preserve the first refusal through later braking/settling");
        var unloaded=driver.physicalObservation();
        check(unloaded!=null && unloaded.clampForceN<policy.minimumClampN && unloaded.driveStopped,
          "The stopped control joint must lose its required preload with zero applied drive");
      } else {
        check(driver.physicalFailureAcquisition()==null,"Accepted physics must not invent a rejecting acquisition");
        check(driver.physicalStopAcknowledged("reference-screw") && !driver.physicalStopAcknowledged("reference-joint"),
          "An accepted stop must acknowledge its actual screw with current-frame zero effort and spindle rest");
        check(reading.result==ScrewdriverContract.OK && observation!=null && observation.clampForceN>30 && observation.driveStopped,
          "Shared driver success needs measured torque, rest, retained clamp and applied-zero acknowledgement");
        var elasticLoad=1e7*Math.abs(policy.pitchM*observation.angleRad/(2*Math.PI)-observation.advanceM);
        check(Math.abs(observation.clampForceN-elasticLoad)<0.01*observation.clampForceN,
          "Measured head-seat clamp must agree with independent elastic thread extension");
        var replay=new FasteningEvidence(resolvedPolicy,"reference-screw",Actuator,"simulation");
        for (sample in acquisitions) replay.observe(sample);
        check(driver.physicalEvidence("reference-joint").length==0,"A design connection cannot substitute for actual supplied screw identity");
        check(replay.phase==Complete,"The shared physical acquisitions must independently replay to acceptance");
        var wrongIdentity=new FasteningEvidence(resolvedPolicy,"reference-joint",Actuator,"simulation");
        for (sample in acquisitions) wrongIdentity.observe(sample);
        check(wrongIdentity.phase==Failed,"A connection identity cannot accept another supplied screw's measurements");
        var unacknowledged=new FasteningEvidence(resolvedPolicy,"reference-screw",Actuator,"simulation");
        for (sample in acquisitions) {
          var detached=FasteningEvidence.copy(sample);detached.observation.driveStopped=false;
          unacknowledged.observe(detached);
        }
        check(unacknowledged.phase!=Complete,"Measured rest cannot replace applied-zero acknowledgement in shared replay");
        check(driver.model==null,"Physical tightening must never substitute process-model torque or seating");
        var withdrawal=new robotkit.manipulation.FasteningRetentionEvidence(replay,"driver",0.019);
        function withdrawalStep():Void {
          step();
          if (withdrawal.phase==Complete) return;
          var supplied=driver.physicalWithdrawalAcquisition();
          if (supplied==null) throw "Withdrawal lost the shared driver's matched physical acquisition";
          var frame=sim.captureFrame();
          var measuredTime=frame.simulationTime(),measuredSequence=Int64.toStr(frame.stepIndex());
          var tip=frame.bodyState(sim.linkBody(0,3)).pose;
          var screwHead=frame.bodyState(sim.objectBody(screw)).pose;
          frame.dispose();
          check(measuredTime==supplied.withdrawal.timeSeconds && measuredSequence==supplied.withdrawal.sequence &&
            Math.abs(supplied.withdrawal.clearanceM-(tip.z-screwHead.z))<1e-9 && supplied.withdrawal.toolId==driver.sensorId,
            "The shared driver must measure actual tool/screw clearance in the same physics frame and step");
          withdrawal.observe(supplied);
          supplied.withdrawal.clearanceM=999;
          var unchanged=driver.physicalWithdrawalAcquisition();
          check(unchanged!=null && unchanged.withdrawal.clearanceM!=999,"Published withdrawal data must be detached");
          check(withdrawal.phase!=Failed,'Measured withdrawal refused: ${withdrawal.failure}');
        }
        outputs.start(false);withdrawalStep();
        check(withdrawal.phase!=Complete,"A stopped screw still in its socket cannot qualify withdrawal");
        outputs.vacuum(false);withdrawalStep();
        check(withdrawal.phase!=Complete,"Socket release without measured clearance cannot qualify withdrawal");
        check(driver.carried()==null,"Release must disconnect the socket without carrying the installed screw");
        var before=sim.objectPose(screw);
        runtime.submitPosition(0,0.02,2);
        for (_ in 0...1000) withdrawalStep();
        check(runtime.snapshot().q.get(0)>0.019,"The actual tool carrier must physically withdraw after release");
        check(withdrawal.phase==Complete,"The actual measured carrier withdrawal must complete the shared retention gate");
        withdrawalAcquisitions=withdrawal.snapshot();
        check(robotkit.manipulation.FasteningRetentionEvidence.replay(replay,"driver",0.019,withdrawalAcquisitions).phase==Complete,
          "Measured physical withdrawal acquisitions must replay through the same gate");
        var retained=driver.physicalObservation();
        check(retained!=null && retained.clampForceN>30 && Math.abs(sim.objectPose(screw).z-before.z)<1e-6,
          "Measured clamp and the dynamic screw must survive socket release and actual carrier withdrawal");
      }
      check(driver.physicalStopAcknowledged("reference-screw"),
        "Accepted and refused joints must independently acknowledge actual zero-effort spindle shutdown");
      sim.removeStepObserver(driverObserver);step();
      check(!driver.physicalStopAcknowledged("reference-screw"),"An old acknowledgement cannot survive an unobserved physics step");
      driverObserver=sim.addStepObserver(driver);step();
      check(driver.physicalStopAcknowledged("reference-screw"),"A new matched acquisition restores an observed shutdown acknowledgement");
      var finalObservation=driver.physicalObservation();
      var name=(hand>0 ? "right" : "left")+(loaded ? "-retained" : "-control");
      var result:Dynamic={version:1,domain:"simulation",caseName:name,hand:hand,loadDependentFriction:loaded,
        outcome:loaded ? "accepted-stop-and-checked-withdrawal" : "refused-post-stop-unloading",
        scope:"shared driver reference joint; accepted stop and shared measured socket/clearance retention gate",
        withdrawalToolId:loaded ? "driver" : null,minimumWithdrawalClearanceM:loaded ? 0.019 : null,withdrawalAcquisitions:withdrawalAcquisitions,
        exclusions:["complete cabinet","presenter/search","supplier calibration","physical tool collision geometry","hardware"],
        connectionId:"reference-joint",fastenerId:"reference-screw",program:program.settings,nominalPolicy:policy,policy:resolvedPolicy,startBinding:startBinding,spindleVelocityDampingNmPerRadps:0.03,
        acquisitions:driver.physicalEvidence("reference-screw"),failure:driver.physicalFailure(),
        rejectingAcquisition:driver.physicalFailureAcquisition(),
        resultObservation:observation,finalObservation:finalObservation,carrierPositionM:runtime.snapshot().q.get(0)};
      if (!armatureCheck) sys.io.File.saveContent(directory+"/"+name+".json",haxe.Json.stringify(result,null,"\t")+"\n");
      reports.push({caseName:name,outcome:Reflect.field(result,"outcome"),acquisitions:driver.physicalEvidence("reference-screw").length});
      check(ScrewdriverSensor.valid(ScrewdriverSensor.values(driver.reading())),"Shared physical feedback must retain the device contract");
      h.stop();driver.beforeReset();
      check(driver.physicalWithdrawalAcquisition()==null,"Reset must clear the previous joint's withdrawal acquisition");
      check(!driver.physicalDriveStarted("reference-screw"),"Reset must clear the previous drive-start event");
      check(!driver.physicalStopAcknowledged("reference-screw"),"Reset must clear the previous screw's physical stop acknowledgement");
      h.dispose();
    } catch (error:Dynamic) {h.dispose();throw error;}
  }
}
