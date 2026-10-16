import cadbridge.CadKinematicCell;
import collisionkit.native.NativeCollisionWorld;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

/** Uses production cabinet CAD solids; no BRep rendering or physics engine. */
class ControllerPlanningTests {
  static function point(x:Float,y:Float,z:Float):Transform3 return new Transform3(new Vec3(x,y,z),Quat.identity());
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void,message:String):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;check(refused,message);
  }
  static function box(r:Float):Array<Array<Float>> return [[for (a in [-1,1]) for (b in [-1,1]) for (c in [-1,1]) for (v in [a*r,b*r,c*r]) v]];
  static function main():Void {
    if (Sys.args().length==1 && Sys.args()[0]=="--exchange") {ToolExchangeTests.run();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--tools") {ToolSetPlanningTests.run();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-fastener-fault") {BackplateFasteningFaultTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-endpoints") {BackplateEndpointTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--terminal-driver-return") {TerminalPresentationTests.run(true);return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--terminal-presentation") {TerminalPresentationTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--cabinet-process-execution") {CabinetProcessExecutionTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--cabinet-process") {CabinetProcessTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--cabinet-run") {CabinetContinuousTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--fastening-fixture-follow") {FasteningPhaseTests.run(true);return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--fastening-phases") {FasteningPhaseTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--panel-transfer") {PanelTransferTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--closure-scene") {ClosureSceneTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--closure-design") {ClosureDesignTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--lifter") {LifterToolTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--harness-execution") {HarnessExecutionTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--harnesses") {HarnessPlanningTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-perception") {BackplatePerceptionTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-guards") {BackplateGuardTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-run") {BackplateAssemblyTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-layout") {BackplateLayoutTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--backplate-scene") {BackplateSceneTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--continuous") {ContinuousControllerTests.main();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--sequence") {checkSequence();return;}
    if (Sys.args().length==1 && Sys.args()[0]=="--paths") {checkPaths();return;}
    var screw=machinekit.standard.SocketHeadCapScrew.metric("M3",12);
    var previewMass=screw.massProperties(machinekit.component.ComponentDetail.Preview).mass;
    var envelopeMass=screw.massProperties(machinekit.component.ComponentDetail.Envelope).mass;
    check(envelopeMass>previewMass && screw.massProperties().mass==previewMass,
      "Requesting an outer envelope must not poison the default hollow/socket mass cache");
    var product=new CabinetProduct(),assembly=product.controllerMountingAssembly([]),definition=assembly.definition();
    var cell=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),[],0);
    try {
      // The actual first controller hole is x=-130 mm, y=65 mm. A 1 mm
      // square gauge passes through flange, support bore and backplate bore.
      cell.add("gauge",point(-0.13,0.065,0.04),box(0.0005));
      cell.translate("gauge",point(-0.13,0.065,0.01),1,0.00025);
      check(Math.abs(cell.pose("gauge").translation.z-0.01)<1e-12,"Actual CAD holes must remain open in the planning scene");
      cell.dispose();
    } catch (error:Dynamic) {cell.dispose();throw error;}
    var blocked=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),[],0);
    try {
      blocked.add("gauge",point(-0.127,0.065,0.04),box(0.0005));
      rejects(() -> blocked.translate("gauge",point(-0.127,0.065,0.01),1,0.00025),
        "An offset gauge must hit actual flange/support material");
      check(blocked.pose("gauge").translation.z>0.01,"Blocked geometry must stop before the target");
      blocked.dispose();
    } catch (error:Dynamic) {blocked.dispose();throw error;}
    var moving=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),["controller"],0);
    try {
      moving.allowInterface("controller","controller-support1");moving.allowInterface("controller","controller-support2");
      var before=moving.pose("controller");
      moving.translate("controller",new Transform3(before.translation.add(new Vec3(0,0,0.05)),before.rotation),1,0.001);
      check(moving.timeSeconds>0.99 && Math.abs(moving.pose("controller-support1").translation.z-0.015)<1e-12,
        "Moving module must preserve the actual prepared supports and continuous clock");
      moving.dispose();
    } catch (error:Dynamic) {moving.dispose();throw error;}
    checkDriverReach(product);
    ToolSetPlanningTests.run();
    Sys.println("Cabinet planning CAD: through-hole passage, surrounding material refusal, module motion and actual arm/socket reach passed.");
    checkPaths();
  }
  public static function checkSequence():Void {
    var scene=CabinetScrewdrivingCell.scene(false,true,null,false,true),assets=CabinetToolExchange.prepare(scene),owner=new CabinetToolExchange(assets);
    owner.run();owner.approachFastening();
    var sequence=new CabinetControllerSequence(owner);
    try {
      sequence.run();
      check(sequence.results.length==2 && sequence.modeledSeconds>0,"Both actual screws must complete their shared runner and clocked process");
      for (step in scene.missions[0].steps) {
        var job=materia.project.SceneScrewInvocation.job(step.screw,scene.missions[0].steps);
        if (job==null) throw "Sequence lost its screw packet";
        var work=owner.worldPose(job.frame);
        var seat=work.compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
        var socket=owner.worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
        check(socket.translation.sub(seat.translation).norm()<0.0005,"Accepted screw must remain at its actual CAD seat");
        check(sequence.attached(job),
          "Accepted actual screw body must remain attached in the persistent contact scene");

      }
      Sys.println('Controller continuous shared runner: both screws attached; ${sequence.planner.timeSeconds} planning seconds, ${sequence.modeledSeconds} modeled seconds.');
      sequence.dispose();owner.dispose();
    } catch (error:Dynamic) {sequence.dispose();owner.dispose();throw error;}
    var first=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[0].screw,scene.missions[0].steps);
    var second=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[1].screw,scene.missions[0].steps);
    if (first==null || second==null) throw "Fault sequence lost its real screw identities";
    var faultOwner=new CabinetToolExchange(assets);faultOwner.run();faultOwner.approachFastening();
    var missing=new CabinetControllerSequence(faultOwner,second.screw);
    try {
      var message:Null<String> = null;
      try missing.run() catch (error:Dynamic) message=Std.string(error);
      check(message!=null && message.indexOf("no screw")>=0,'An absent second screw must fail through the shared runner presence gate: $message');
      check(missing.results.length==1 && missing.attached(first) && !missing.present(second.screw),
        "Missing second screw must preserve the completed first attachment in the same scene");
      Sys.println("Controller continuous fault: absent second screw refused, first attachment preserved.");
      missing.dispose();faultOwner.dispose();
    } catch (error:Dynamic) {missing.dispose();faultOwner.dispose();throw error;}
  }
  static function checkDriverReach(product:CabinetProduct):Void {
    var robot=new CabinetPlanningRobot();
    var screw=machinekit.standard.SocketHeadCapScrew.metric("M3",12);
    var work=product.controllerMountingAssembly(),poses=work.solvedPoses();
    var origin=materia.assembly.AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-12);
    for (i in 1...3) {
      var body=poses.get('controller-screw$i');
      if (body==null) throw "Planning fastening lost the actual CAD seat";
      var socket=materia.assembly.AssemblyFrames.compose(origin,materia.assembly.AssemblyFrames.compose(body,screw.driveFrame()));
      var master=materia.assembly.AssemblyFrames.compose(socket,materia.assembly.AssemblyFrames.inverse(robot.toolMountTtcp));
      var solved=robot.solveToolFrame(socket);
      check(solved,'Controller screw $i socket must be reachable with the actual driver TCP and arm limits');
      var actual=robot.flange();
      var error=Math.sqrt(Math.pow(actual.x-master.x,2)+Math.pow(actual.y-master.y,2)+Math.pow(actual.z-master.z,2));
      check(error<0.005,"Independent FK must agree with the requested flange pose within 5 micrometres");
      check(new Quat(actual.qx,actual.qy,actual.qz,actual.qw).angularDistance(new Quat(master.qx,master.qy,master.qz,master.qw))<0.00005,
        "Independent FK must preserve full socket orientation");
    }
    var impossible=materia.assembly.AssemblyFrames.translation(5000,0,5000);
    var before=robot.coordinates();
    check(!robot.solveFlange(impossible),
      "An unreachable cabinet target must be refused");
    impossible.x=Math.NaN;check(!robot.solveFlange(impossible),"A nonfinite target must be refused");
    for (i in 0...before.length) check(robot.coordinates()[i]==before[i],"A failed IK solve must preserve the last accepted arm state");
  }

  static function checkPaths():Void {
    var scene=CabinetScrewdrivingCell.scene(false,false,null,false,true),planner=new CabinetPathPlanner(scene);
    var state=new cadkit.modeling.AssemblyState(scene.assemblyDefinition,scene.assemblyState);
    var start=[for (i in 1...7) state.joint('arm/j$i')];
    check(planner.certify(start,start), 'Initial robot clearance: ${planner.failure}');
    var job=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[0].screw,scene.missions[0].steps);
    if (job==null) throw "Cabinet path test lost its actual job";
    var pick=job.pickup;if (pick==null) throw "Cabinet path test lost its actual pickup frame";
    var active:Null<String> = job.screw;
    var motion=planner.motion([for (_ in 0...6) 1.0],() -> active);
    function play(frame:materia.assembly.AssemblyRecord.AssemblyFrame):Void {
      motion.move(metric(frame),false);
      for (_ in 0...100000) {if (motion.completed() || motion.failure()!=null) break;motion.update(0.02);}
      check(motion.completed(),'Actual certified joint playback: ${motion.failure()}');
      var tcp=planner.state.worldConnector("arm/tool/driver/carrier","tcp");
      check(metric(tcp).translation.sub(metric(frame).translation).norm()<0.000005 &&
        metric(tcp).rotation.angularDistance(metric(frame).rotation)<0.00005,
        "Actual full-cell FK must reach the requested socket after joint playback");
    }
    var presenter=state.worldPose(job.presenter),screwPose=state.worldPose(job.screw);
    var pickup=materia.assembly.AssemblyFrames.compose(presenter,{x:pick.x*1000,y:pick.y*1000,z:pick.z*1000,
      qx:pick.qx,qy:pick.qy,qz:pick.qz,qw:pick.qw});
    var robot=new CabinetPlanningRobot();
    check(robot.solveToolFrame(pickup),"Actual first presenter must be reachable");
    var contact=robot.coordinates();
    check(planner.certify(start,contact,job.screw),'Pickup path clearance: ${planner.failure}');
    var initialTcp=state.worldConnector("arm/tool/driver/carrier","tcp");
    play(pickup);play(initialTcp);
    // The contact pickup/retract section remains the physical primitive.
    // This declares its nominal post-retract planning boundary; it is not a
    // substitute for measured seal/engagement evidence from that owner.
    var handoff=new Transform3(new Vec3((screwPose.x+initialTcp.x-pickup.x)*0.001,
      (screwPose.y+initialTcp.y-pickup.y)*0.001,(screwPose.z+initialTcp.z-pickup.z)*0.001),
      new Quat(screwPose.qx,screwPose.qy,screwPose.qz,screwPose.qw));
    var stale=planner.coordinates();stale[0]+=0.001;
    rejects(() -> planner.carry(job.screw,handoff,stale),"Pickup handoff must match the current robot state");
    planner.carry(job.screw,handoff,planner.coordinates());
    var work=state.worldPose(job.frame);
    var entry=materia.assembly.AssemblyFrames.compose(work,{x:job.entry.x*1000,y:job.entry.y*1000,z:job.entry.z*1000,
      qx:job.entry.qx,qy:job.entry.qy,qz:job.entry.qz,qw:job.entry.qw});
    var axis=materia.assembly.AssemblyFrames.transformVector(entry,0,0,1);
    entry.x-=axis.x*40;entry.y-=axis.y*40;entry.z-=axis.z*40;
    check(robot.solveToolFrame(entry),"Actual work approach must be reachable");
    play(entry);
    var atWork=planner.coordinates();
    check(metric(planner.state.worldPose(job.screw)).translation.sub(handoff.translation).norm()>0.1,
      "Carried CAD screw must follow the robot during continuous joint playback");
    var socket=metric(work).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
    planner.observeScrew(job.screw,socket.compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket).inverse()));
    active=null;
    var completedPose=planner.state.worldPose(job.screw),firstClock=planner.timeSeconds;
    check(planner.certify(atWork,atWork),"Updated first-screw geometry must preserve work-approach clearance");
    var second=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[1].screw,scene.missions[0].steps);
    if (second==null) throw "Cabinet path lost the second actual screw";
    var pick2=second.pickup;if (pick2==null) throw "Second screw lost its pickup frame";
    var pickup2=materia.assembly.AssemblyFrames.compose(state.worldPose(second.presenter),scaled(pick2));
    var pickAxis=materia.assembly.AssemblyFrames.transformVector(pickup2,0,0,1);
    var approach2=materia.assembly.AssemblyFrames.compose(pickup2,materia.assembly.AssemblyFrames.identity());
    approach2.x-=pickAxis.x*40;approach2.y-=pickAxis.y*40;approach2.z-=pickAxis.z*40;
    check(robot.solveToolFrame(approach2),"Second pickup approach must be reachable");
    play(approach2);
    var atSecond=planner.coordinates();
    check(robot.solveToolFrame(pickup2),"Second actual pickup must be reachable");
    active=second.screw;
    play(pickup2);play(approach2);atSecond=planner.coordinates();
    var body2=state.worldPose(second.screw);
    planner.carry(second.screw,new Transform3(new Vec3((body2.x+approach2.x-pickup2.x)*0.001,
      (body2.y+approach2.y-pickup2.y)*0.001,(body2.z+approach2.z-pickup2.z)*0.001),
      new Quat(body2.qx,body2.qy,body2.qz,body2.qw)),atSecond);
    var work2=state.worldPose(second.frame),entry2=materia.assembly.AssemblyFrames.compose(work2,scaled(second.entry));
    var axis2=materia.assembly.AssemblyFrames.transformVector(entry2,0,0,1);
    entry2.x-=axis2.x*40;entry2.y-=axis2.y*40;entry2.z-=axis2.z*40;
    check(robot.solveToolFrame(entry2),"Second actual work approach must be reachable");
    play(entry2);
    check(planner.timeSeconds>firstClock && metric(planner.state.worldPose(job.screw)).translation.sub(metric(completedPose).translation).norm()<1e-12,
      "Second-screw playback must preserve the same clock and completed first-screw geometry");
    motion.move(metric(approach2),false);
    var certified=planner.coordinates(),certifiedClock=planner.timeSeconds;
    planner.obstacle("new-remote-fixture",box(0.001)[0],point(5,5,5));
    motion.update(0.02);
    check(motion.failure()!=null && planner.timeSeconds==certifiedClock,
      "A newly observed scene must invalidate an outstanding path before its next sample");
    for (i in 0...6) check(planner.coordinates()[i]==certified[i],"An invalidated certificate must preserve the last accepted joint state");
    motion=planner.motion([for (_ in 0...6) 1.0],() -> active);
    var bad=start.copy();bad[0]=1e6;
    check(!planner.certify(bad,atSecond,second.screw),"A geometrically convenient but out-of-limits path must be refused");
    bad[0]=Math.NaN;check(!planner.certify(bad,atSecond,second.screw),"Nonfinite joint paths must be refused");
    planner.withCollisionChecks(() -> {
      check(planner.certify(atSecond,atSecond,second.screw),"A clear chord must certify before a new obstruction is observed");
      var obstruction=approach2;
      planner.obstacle("new-fixture",box(0.001)[0],point(obstruction.x*0.001,obstruction.y*0.001,obstruction.z*0.001));
      check(!planner.certify(atSecond,atSecond,second.screw),"A new fixture must invalidate clearance even after a held-body snapshot was created");
      check(planner.failure!=null && planner.failure.indexOf("new-fixture")>=0,"Refusal must identify the newly observed obstacle");
      return true;
    });
    var before=planner.coordinates(),clock=planner.timeSeconds;
    rejects(() -> motion.move(metric(approach2),false),"A blocked joint playback request must be refused before movement");
    check(planner.timeSeconds==clock,"A blocked request must not advance the planning clock");
    for (i in 0...6) check(planner.coordinates()[i]==before[i],"A blocked request must preserve the actual robot state");
    rejects(() -> motion.move(metric(entry2),true),"Air certificates cannot qualify a physical contact primitive");
    Sys.println('Cabinet actual robot joint playback, carried air paths and obstacle/limit refusals passed; ${planner.timeSeconds} planning seconds.');
  }

  static function metric(p:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3
    return new Transform3(new Vec3(p.x*0.001,p.y*0.001,p.z*0.001),new Quat(p.qx,p.qy,p.qz,p.qw));
  static function scaled(p:materia.assembly.AssemblyRecord.AssemblyFrame):materia.assembly.AssemblyRecord.AssemblyFrame
    return {x:p.x*1000,y:p.y*1000,z:p.z*1000,qx:p.qx,qy:p.qy,qz:p.qz,qw:p.qw};

}
