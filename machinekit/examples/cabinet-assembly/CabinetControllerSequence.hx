import processkit.screwdriving.ScrewdrivingMotion;
import processkit.screwdriving.ScrewdrivingRunner;
import processkit.screwdriving.ScrewScenePlan;
import processkit.simulation.KinematicScrewdrivingMotion;
import processkit.simulation.PlanningScrewdriver;
import processkit.screwdriving.ScrewPlan;
import materia.project.SceneArtifact;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.assembly.AssemblyFrames;
import robotkit.spatial.Transform3;

typedef CabinetCompletedFastening = {
  job:SceneScrew,result:processkit.screwdriving.ScrewdrivingRunner.TighteningResult,
  startedAt:Float,finishedAt:Float,socketReleased:Bool
};

private class CabinetControllerMotion implements ScrewdrivingMotion {
  final air:processkit.simulation.JointScrewdrivingMotion;
  final contact:ScrewdrivingMotion;
  final cell:CabinetControllerSequence;
  var active:ScrewdrivingMotion;
  var sample:Transform3->Float->Void;
  public function new(cell:CabinetControllerSequence) {
    this.cell=cell;
    air=cell.planner.motion([for (_ in 0...6) 1.0],() -> cell.job.screw,[for (_ in 0...6) 0.5],false,cell.flangeTtcp);
    var robot=new CabinetPlanningRobot(cell.scene);
    sample=(pose,dt) -> {
      robot.setCoordinates(cell.planner.coordinates());
      var target=pose.compose(cell.flangeTtcp.inverse()),p=target.translation,q=target.rotation;
      if (!robot.solveFlange({x:p.x*1000,y:p.y*1000,z:p.z*1000,qx:q.x,qy:q.y,qz:q.z,qw:q.w}))
        throw "Controller contact pose is outside actual arm reach";
      var actual=CabinetToolExchange.metric(robot.flange()).compose(cell.flangeTtcp);
      if (actual.translation.sub(pose.translation).norm()>0.000005 || actual.rotation.angularDistance(pose.rotation)>0.00005)
        throw "Independent CAD FK disagrees with the planning process target";
      cell.planner.processCoordinates(robot.coordinates(),dt,cell.job.screw);
    };
    contact=new KinematicScrewdrivingMotion(() -> cell.tcp(),sample,0.05,0.02,null,0.00005);
    active=air;
  }
  public function move(pose:Transform3,isContact:Bool):Void {
    if (!isContact) cell.leavePickup();
    active=isContact ? contact : air;
    if (isContact) active.move(pose,true);
    else cell.planner.withCollisionChecks(() -> {active.move(pose,false);return true;});
  }
  public function feed(pose:Transform3,dt:Float):Void sample(pose,dt);
  public function update(dt:Float):Void {if (active==air) air.finishEdge();else active.update(dt);}
  public function completed():Bool return active.completed();
  public function failure():Null<String> return active.failure();
  public function synchronize():Void active.synchronize();
  public function stop():Void active.stop();
  public function stopped():Bool return active.stopped();
  public function resetAfterSafety():Void {air.resetAfterSafety();contact.resetAfterSafety();}
  public function abort():Void active.abort();
}

/** One canonical kinematic scene and shared process model, using the shared
 * runner through pickup, entry, process and attachment.
 * Can continue the actual tool-exchange owner without resetting its state.
 * The independent contact-placement campaign remains the seating physics gate.
 */
class CabinetControllerSequence {
  public final planner:CabinetPathPlanner;
  public static inline final DT=0.05;
  public final results:Array<processkit.screwdriving.ScrewdrivingRunner.TighteningResult> = [];
  public var job(default,null):SceneScrew;
  public var modeledSeconds(default,null)=0.0;
  public final scene:SceneArtifact.SceneArtifactData;
  public final flangeTtcp:Transform3;
  final exchange:CabinetToolExchange;
  final absentScrew:Null<String>;
  final motion:CabinetControllerMotion;
  var plan:ScrewPlan;
  final process:PlanningScrewdriver;
  final rated:SceneArtifact.SceneArtifactScrewdriver;
  final runner:ScrewdrivingRunner;
  final onCompleted:Null<CabinetCompletedFastening->Void>;
  final jobs:Map<String,SceneScrew> = [];
  final initialJobs:Array<String>;
  final accepted:Map<String,Bool> = [];
  var failed=false;
  public function new(exchange:CabinetToolExchange,?absentScrew:String,?onCompleted:CabinetCompletedFastening->Void,?initialJobs:Array<String>) {
    this.exchange=exchange;this.scene=exchange.assets.scene;this.onCompleted=onCompleted;this.absentScrew=absentScrew;
    var all:Array<String> = [];
    for (step in scene.missions[0].steps) {
      var selected=materia.project.SceneScrewInvocation.job(step.screw,scene.missions[0].steps);
      if (selected==null || jobs.exists(selected.screw)) throw "Cabinet fastening needs distinct actual screw jobs";
      jobs.set(selected.screw,selected);all.push(selected.screw);
    }
    this.initialJobs=initialJobs==null ? all : initialJobs.copy();
    requireSeated(resolve(this.initialJobs),scene,exchange);
    if (exchange.active!="driver") throw "Controller continuation needs its picked driver";
    if (absentScrew!=null && !jobs.exists(absentScrew)) throw "Missing screw must name a supplied occurrence";
    planner=exchange.planner;
    var flange=metric(planner.state.worldConnector("arm/toolFlange","face"));
    flangeTtcp=flange.inverse().compose(tcp());
    rated=scene.robotTools[0].screwdriver;
    process=new PlanningScrewdriver({strokeMm:rated.strokeMm,maxSpeed:rated.maxSpeed,maxTorque:rated.maxTorque,springRate:rated.springRate});
    motion=new CabinetControllerMotion(this);
    runner=new ScrewdrivingRunner(motion,process,() -> present(job.screw),null,null,_ -> exchange.engageScrew(job));
  }
  public function leavePickup():Void {
    if (exchange.cell.parent(job.screw)==rated.bitMember) exchange.leavePickup(job);
  }
  public function tcp():Transform3 return exchange.toolFrame();
  public function present(id:String):Bool return id!=absentScrew && exchange.cell.parent(id)==null;
  public function attached(job:SceneScrew):Bool return accepted.exists(job.screw) && exchange.cell.parent(job.screw)==job.frame;
  function resolve(ids:Array<String>):Array<SceneScrew> {
    if (ids==null || ids.length==0) throw "Fastening phase needs explicit nonempty screw identities";
    var seen:Map<String,Bool> = [];
    var selected:Array<SceneScrew> = [];
    for (id in ids) {
      var bound=jobs.get(id);
      if (bound==null || bound.screw!=id || seen.exists(id) || accepted.exists(id)) throw "Unknown, repeated or already accepted phase screw: "+id;
      seen.set(id,true);selected.push(bound);
    }
    return selected;
  }
  static function requireSeated(selected:Array<SceneScrew>,scene:SceneArtifact.SceneArtifactData,exchange:CabinetToolExchange):Void {
    for (candidate in selected) exchange.requireSeatedModule(candidate.clamped);
  }
  public function run():Void runJobs(initialJobs);
  /** Execute an explicit phase on this persistent runner/contact scene. Later
   * unseated jobs are not preconditions; accepted screws can never run twice.
   * The optional recipe guard is checked for every job before phase motion.
   */
  public function runJobs(ids:Array<String>,?validate:SceneScrew->Void,?completed:CabinetCompletedFastening->Void):Void {
    if (failed) throw "Failed fastening sequence needs explicit recovery before reuse";
    if (exchange!=null && exchange.active!="driver") throw "Fastening phase requires the picked driver";
    var selectedJobs=resolve(ids);
    requireSeated(selectedJobs,scene,exchange);
    if (validate!=null) for (selected in selectedJobs) validate(selected);
    try execute(selectedJobs,completed==null ? onCompleted : completed) catch (error:Dynamic) {failed=true;throw error;}
  }
  function execute(selectedJobs:Array<SceneScrew>,completed:Null<CabinetCompletedFastening->Void>):Void {
    for (selected in selectedJobs) {
      job=selected;
      var startedAt=planner.timeSeconds;
      plan=ScrewScenePlan.plan(job,exchange.worldPose(job.presenter),exchange.worldPose(job.frame));
      process.configure({slot:job.slot,program:plan.program,joint:ScrewScenePlan.joint(job,rated.springRate),
        present:() -> present(job.screw),pickup:() -> exchange.pickupScrew(job),
        geometry:() -> {
          var actual=exchange.worldPose(job.screw).compose(ScrewScenePlan.frame(job.socket));
          var error=plan.entry.inverse().compose(actual);
          return {screwPresent:exchange.cell.parent(job.screw)==rated.bitMember,
            vacuum:true,start:false,angle:0,strokeMm:plan.strokeMm,
            radialErrorMm:Math.sqrt(error.translation.x*error.translation.x+error.translation.y*error.translation.y)*1000,
            axialErrorMm:Math.abs(error.translation.z)*1000,axisAngle:error.rotation.angularDistance(robotkit.spatial.Quat.identity()),damagedLeadIn:false};
        },engage:() -> exchange.requireEngagedScrew(job),
        advance:(advance,dt) -> {
          if (!Math.isFinite(advance) || advance<0 || advance>plan.runDownMm) throw "Modeled feed exceeds its named CAD rundown";
          motion.feed(ScrewPlan.along(plan.entry,advance/1000),dt);
        },
        retain:() -> exchange.attachScrew(job,exchange.worldPose(job.screw))});
      exchange.prepareScrew(job);
      planner.withCollisionChecks(() -> {
        runner.run(plan);
        for (_ in 0...30000) {
          if (!runner.running()) break;
          var clock=planner.timeSeconds;
          runner.update(DT,process.reading());
          if (planner.timeSeconds==clock) {
            if (process.process!=null && process.reading().vacuum) modeledSeconds+=DT;
            process.update(DT);
            if (planner.timeSeconds==clock) planner.wait(DT);
          }
        }
        return true;
      });
      if (!runner.completed() || exchange.cell.parent(job.screw)!=job.frame || runner.tighteningResult==null)
        throw 'Controller screw ${job.screw} failed: ${runner.failure()}';
      accepted.set(job.screw,true);results.push(cast runner.tighteningResult);
      exchange.finishScrew(job);
      if (completed!=null) completed({job:job,result:cast runner.tighteningResult,startedAt:startedAt,
        finishedAt:planner.timeSeconds,socketReleased:!process.reading().vacuum});
      Sys.println('Fastened ${job.screw} at ${planner.timeSeconds} planning seconds.');
    }
  }
  static function metric(p:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3 return CabinetToolExchange.metric(p);
  public function dispose():Void {}
}
