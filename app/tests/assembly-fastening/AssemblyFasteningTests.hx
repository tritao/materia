import app.ApplicationSimulation;
import app.AssemblyFasteningObserver;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import haxe.Int64;
import machinekit.assembly.AssemblyFasteningCapture;
import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import robotkit.world.RobotWorld;

/** Scripted evidence, native registration/reset and optional first-drive checks.
 * No completed cabinet tightening or supplier qualification is claimed.
 */
class AssemblyFasteningTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;
    check(refused,"Invalid assembly capture binding was accepted");
  }
  static function policy():FasteningConfig return {
    pitchM:0.001,advanceM:0.001,depthToleranceM:0.0001,leadToleranceM:0.0001,driveSpeedRadps:2,
    targetTorqueNm:0.1,torqueToleranceNm:0.01,maximumTorqueNm:0.2,maximumRundownTorqueNm:0.05,
    minimumClampN:5,maximumClampN:100,stableSeconds:0.03,timeoutSeconds:10,maximumSampleAgeSeconds:0.02,
    restAngularSpeedRadps:0.01,restAxialSpeedMps:0.00001,reverseToleranceRad:0.1
  };
  static function recipe(fastener:String="screw",tool:String="driver",?configuration:FasteningConfig,leadInM:Float=0.0003):AssemblyRecipe return new AssemblyRecipe({
    version:AssemblyRecipe.VERSION,product:"synthetic-application-capture",lengthUnit:"mm",parts:[fastener],tools:[tool],connections:[],
    operations:[{id:"install",label:"Synthetic installation",skill:"screwdrive",executor:"robot",requires:[],
      parts:[fastener],tools:[tool],recovery:"Inspect and rework",checks:[{id:"secured",kind:"fastener",subject:fastener,
        fasteningScope:"installed",fasteningPolicy:configuration==null ? policy() : configuration,fasteningTorqueSource:Actuator,fasteningLeadInM:leadInM,
        fasteningRetention:{toolId:tool,minimumClearanceM:0.02}}]}]});
  static function sample(index:Int):FasteningRetentionAcquisition {
    var sequence=Int64.toStr(Int64.parseString("9007199254740993")+Int64.ofInt(index)),time=index*0.01;
    return {acquisition:{domain:"simulation",sequence:sequence,receivedClock:"fixture",receivedAt:time,torqueSource:Actuator,
      observation:{sourceClock:"fixture",timeSeconds:time,fastenerId:"screw",present:true,driveStopped:index>=10,
        angleRad:index==0 ? 0 : 2*Math.PI,advanceM:index==0 ? 0 : 0.001,angularSpeedRadps:0,axialSpeedMps:0,
        torqueNm:index<10 ? 0.1 : 0,clampForceN:index==0 ? 0 : 20}},
      withdrawal:{sourceClock:"fixture",timeSeconds:time,sequence:sequence,fastenerId:"screw",toolId:"driver",
        socketReleased:index>=15,clearanceM:index>=15 ? 0.021 : 0}};
  }
  static function start():ScrewStartObservation {
    var first=sample(0).acquisition;
    return {fastenerId:"screw",sourceClock:"fixture",timeSeconds:0,sequence:first.sequence,
      axisMember:[0,0,1],entryHeadMember:[0,0,0],seatHeadMember:[0,0,0.001],startHeadMember:[0,0,0]};
  }
  static function scripted():Dynamic {
    var run=new AssemblyRun(recipe(),"simulation"),capture=new AssemblyFasteningCapture(run,"install","secured");
    var incoming:Null<FasteningRetentionAcquisition> = null;
    var current={sequence:"0",timeSeconds:0.0};
    var active=false;
    var observer=new AssemblyFasteningObserver(capture,() -> incoming,() -> start(),() -> current,() -> active);
    observer.afterSimulationStep(Int64.ofInt(1000));
    check(capture.phase==Rundown,"Capture must wait for its first acquired drive frame");
    var other=sample(0);other.acquisition.observation.fastenerId="previous-screw";incoming=other;
    observer.afterSimulationStep(Int64.ofInt(1001));
    incoming=sample(0);observer.afterSimulationStep(Int64.ofInt(1002));
    check(capture.driveAcquisitions().length==0,"Pre-drive owner acquisitions must not start recipe evidence");
    active=true;
    for (index in 0...30) {
      incoming=sample(index);current={sequence:incoming.acquisition.sequence,timeSeconds:incoming.acquisition.observation.timeSeconds};
      // Logical sensor time need not equal the physics acquisition's own clock.
      observer.afterSimulationStep(Int64.ofInt(1002+index));
      if (capture.phase==Complete) break;
    }
    check(capture.phase==Complete,"Observer must collect continuous drive, release and stable withdrawal");
    capture.complete();
    var report=run.report();observer.close("Session reset");
    check(capture.phase==Failed && run.finished(),"Reset must invalidate the capture while preserving the completed historical record");
    rejects(() -> capture.complete());

    for (fault in ["frame-sequence","frame-time","missing","missing-first","fastener","fastener-first","reader","start","cycle","reset"]) {
      var candidate=new AssemblyFasteningCapture(new AssemblyRun(recipe(),"simulation"),"install","secured");
      var value:Null<FasteningRetentionAcquisition> = sample(0),frame={sequence:sample(0).acquisition.sequence,timeSeconds:0.0};
      var broken=false,ownerActive=true;
      var adapter=new AssemblyFasteningObserver(candidate,() -> {if (broken) throw "Reader disconnected";return value;},
        () -> fault=="start" ? null : start(),() -> frame,() -> ownerActive);
      if (fault=="fastener-first" && value!=null) value.acquisition.observation.fastenerId="other";
      if (fault=="missing-first") value=null;
      adapter.afterSimulationStep(Int64.ofInt(1));
      value=sample(1);frame={sequence:value.acquisition.sequence,timeSeconds:0.01};
      switch fault {
        case "frame-sequence": frame.sequence="1";
        case "frame-time": frame.timeSeconds=0.02;
        case "missing": value=null;
        case "missing-first": {}
        case "fastener-first": {}
        case "fastener": value.acquisition.observation.fastenerId="other";
        case "reader": broken=true;
        case "start": {}
        case "cycle": ownerActive=false;
        case "reset": adapter.close("Session replaced");
      }
      adapter.afterSimulationStep(Int64.ofInt(2));
      check(candidate.phase==Failed,'Observer must passively refuse $fault');
      var reason=candidate.failure;adapter.close("Later reset");
      check(candidate.failure==reason,"Reset must preserve an earlier acquisition refusal");
      rejects(() -> candidate.evidence());
    }
    return haxe.Json.parse(report);
  }
  static function nativeLifecycle(firstDrive:Bool):Void {
    var scene=CabinetScrewdrivingCell.scene(true),job=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[0].screw,scene.missions[0].steps);
    if (job==null) throw "Native binding fixture lost its screw job";
    var document=new ProjectDocumentSession(null,false);
    document.openGeneratedProject(new ProjectArtifactLoader().load(materia.project.SceneArtifact.encode(scene)),
      sys.FileSystem.fullPath("../../../machinekit/examples/cabinet-assembly/physical-fastening.project.json"));
    var simulation=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO,{noSlipIterations:firstDrive ? 1 : 0});
    simulation.setTimestep(0.001);
    try {
      check(simulation.rebuild(document.sensors,document.scene,document),'Native assembly capture rebuild: ${simulation.error}');
      var mission=simulation.missionPlayer();if (mission==null) throw "Native binding fixture lost its mission";
      var owners=@:privateAccess mission.screwdrivers;
      if (owners.length!=1) throw "Native binding fixture lost its tool owner";
      var owner=owners[0],inertia=@:privateAccess owner.spindleInertia,feedMass=@:privateAccess owner.feedMass;
      check(inertia>0 && feedMass>0,"Physical fixture needs actual positive tool inertia and feed mass");
      sys.FileSystem.createDirectory("build");
      sys.io.File.saveContent("build/tool-parameters.json",haxe.Json.stringify({version:1,
        scope:"derived CAD tool parameters; not a measured supplier qualification or full coupled effective inertia",
        spindleInertiaKgM2:inertia,feedMassKg:feedMass,physicalProfile:job.physicalTightening,program:job.program},null,"\t")+"\n");
      // Registration alone uses a synthetic policy. The bounded drive diagnostic
      // must bind the actual job policy and its qualified geometric lead-in.
      var reference=recipe(job.screw,"arm/tool/driver/carrier.screwdriver",
        firstDrive ? processkit.screwdriving.ScrewScenePlan.physicalPolicy(job).configuration() : null,
        firstDrive ? job.simulation.leadInMm/1000 : 0.0003),run=new AssemblyRun(reference,"simulation");
      rejects(() -> mission.captureAssemblyFastening(new AssemblyRun(reference,"physical"),"install","secured",0));
      rejects(() -> mission.captureAssemblyFastening(new AssemblyRun(recipe(),"simulation"),"install","secured",0));
      rejects(() -> mission.captureAssemblyFastening(run,"install","secured",99));
      var capture=mission.captureAssemblyFastening(run,"install","secured",0);
      rejects(() -> mission.captureAssemblyFastening(run,"install","secured",0));
      simulation.step();simulation.step();
      check(capture.phase==Rundown && run.completed().length==0,"Pickup motion cannot create fastening evidence or complete an operation");
      if (firstDrive) {
        var ticks=2;
        while (capture.driveAcquisitions().length<32 && ticks<30000) {
          simulation.step();ticks++;
          check(capture.phase!=Failed,'First-drive capture refused: ${capture.failure}');
          if (ticks%1000==0) {Sys.println('First-drive diagnostic: $ticks physics steps');Sys.stdout().flush();}
        }
        var acquired=capture.driveAcquisitions(),ownerFrames=owner.physicalEvidence(job.screw),binding=owner.physicalStart();
        if (binding==null) throw "Native diagnostic lost its measured drive start";
        check(acquired.length==32,"Native diagnostic must acquire the first 32 drive frames");
        check(ownerFrames.length==32 && haxe.Json.stringify(acquired)==haxe.Json.stringify(ownerFrames),
          "Production capture must match the entire owner evidence prefix from its first drive acquisition");
        check(binding.sequence==acquired[0].sequence,"Capture must start at the measured drive boundary");
        check(capture.phase==Rundown && run.completed().length==0,"A bounded drive prefix cannot qualify an installed joint");
        sys.io.File.saveContent("build/first-drive.json",haxe.Json.stringify({version:1,
          scope:"first 32 actual owner drive acquisitions only; no completed tightening or withdrawal qualification",
          start:binding,acquisitions:acquired,physicsSteps:ticks},null,"\t")+"\n");
      }
      check(simulation.reset(),"Native fixture reset failed");
      check(capture.phase==Failed,"Native mission reset must close its registered capture");
      var fresh=mission.captureAssemblyFastening(new AssemblyRun(reference,"simulation"),"install","secured",0);
      mission.releaseAssemblyFastening(fresh);
      check(fresh.phase==Failed,"Explicit observer release must invalidate its capture");
      rejects(() -> mission.releaseAssemblyFastening(fresh));
      var replaced=mission.captureAssemblyFastening(new AssemblyRun(reference,"simulation"),"install","secured",0);
      simulation.clear();
      check(replaced.phase==Failed,"Replacing the native world must close the old mission's captures");
    } catch (error:Dynamic) {simulation.clear();throw error;}
  }
  public static function main():Void {
    var arguments=Sys.args();
    check(arguments.length==0 || (arguments.length==1 && arguments[0]=="first-drive"),"Usage: assembly-fastening [first-drive]");
    var firstDrive=arguments.length==1,report=scripted();nativeLifecycle(firstDrive);
    sys.FileSystem.createDirectory("build");
    sys.io.File.saveContent("build/evaluation.json",haxe.Json.stringify({version:1,
      scope:firstDrive ? "scripted evidence, native binding/reset and actual first-drive prefix; no completed tightening" :
        "scripted owner-frame evidence and native binding/reset only; no executed cabinet tightening",scriptedRun:report,
      nativeLifecyclePassed:true,firstDrivePrefixPassed:firstDrive},null,"\t")+"\n");
    Sys.println("Assembly mission capture: owner-frame continuity, passive refusal, explicit completion and native reset/replacement passed.");
  }
}
