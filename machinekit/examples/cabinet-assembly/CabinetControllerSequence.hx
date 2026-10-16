import processkit.screwdriving.ScrewdrivingMotion;
import processkit.screwdriving.ScrewdrivingRunner;
import processkit.screwdriving.ScrewScenePlan;
import processkit.simulation.KinematicScrewdrivingMotion;
import processkit.simulation.ProcessScrewdriverHandoff;
import materia.project.SceneArtifact;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.assembly.AssemblyFrames;
import robotkit.spatial.Transform3;

typedef CabinetCompletedFastening = {
  job:SceneScrew,result:processkit.screwdriving.ScrewdrivingRunner.TighteningResult,
  startedAt:Float,finishedAt:Float,socketReleased:Bool
};

private class CabinetControllerMotion implements ScrewdrivingMotion {
  final air:ScrewdrivingMotion;
  final contact:ScrewdrivingMotion;
  final cell:CabinetControllerSequence;
  var active:ScrewdrivingMotion;
  public function new(cell:CabinetControllerSequence) {
    this.cell=cell;
    air=cell.planner.motion([for (_ in 0...6) 1.0],() -> cell.job.screw,[for (_ in 0...6) 0.5],false,cell.flangeTtcp);
    var robot=new CabinetPlanningRobot(cell.scene);
    contact=new KinematicScrewdrivingMotion(() -> cell.tcp(),(pose,dt) -> {
      robot.setCoordinates(cell.planner.coordinates());
      var target=pose.compose(cell.flangeTtcp.inverse()),p=target.translation,q=target.rotation;
      if (!robot.solveFlange({x:p.x*1000,y:p.y*1000,z:p.z*1000,qx:q.x,qy:q.y,qz:q.z,qw:q.w}))
        throw "Controller contact pose is outside actual arm reach";
      cell.planner.contactCoordinates(robot.coordinates(),dt);
    },0.05,0.02,null,0.00005);
    active=air;
  }
  public function move(pose:Transform3,isContact:Bool):Void {
    var body=cell.contact.bodies.get(cell.job.screw);
    if (!isContact && body!=null && cell.contact.driver.carried()==body)
      cell.planner.carry(cell.job.screw,cell.contact.partPose(cell.job.screw),cell.planner.coordinates());
    active=isContact ? contact : air;
    if (isContact) active.move(pose,true);
    else cell.planner.withCollisionChecks(() -> {active.move(pose,false);return true;});
  }
  public function update(dt:Float):Void active.update(dt);
  public function completed():Bool return active.completed();
  public function failure():Null<String> return active.failure();
  public function synchronize():Void active.synchronize();
  public function stop():Void active.stop();
  public function stopped():Bool return active.stopped();
  public function resetAfterSafety():Void {air.resetAfterSafety();contact.resetAfterSafety();}
  public function abort():Void active.abort();
}

/** Seated-controller reference: one CAD/clock and one persistent local driver
 * scene, using the shared runner through pickup, entry, process and attachment.
 * Can continue the actual tool-exchange owner without resetting its state.
 * The independent contact-placement campaign remains the seating physics gate.
 */
class CabinetControllerSequence {
  public final planner:CabinetPathPlanner;
  public final contact:CabinetDriverContact;
  public final results:Array<processkit.screwdriving.ScrewdrivingRunner.TighteningResult> = [];
  public var job(default,null):SceneScrew;
  public var modeledSeconds(default,null)=0.0;
  public final scene:SceneArtifact.SceneArtifactData;
  public final flangeTtcp:Transform3;
  final exchange:Null<CabinetToolExchange>;
  final process:ProcessScrewdriverHandoff;
  final runner:ScrewdrivingRunner;
  final onCompleted:Null<CabinetCompletedFastening->Void>;
  final jobs:Map<String,SceneScrew> = [];
  final initialJobs:Array<String>;
  final accepted:Map<String,Bool> = [];
  var failed=false;
  public function new(scene:SceneArtifact.SceneArtifactData,?absentScrew:String,?physical:cadbridge.AssemblySimulationBridge.AssemblyPhysicalData,?exchange:CabinetToolExchange,?onCompleted:CabinetCompletedFastening->Void,?initialJobs:Array<String>) {
    this.scene=scene;this.exchange=exchange;this.onCompleted=onCompleted;
    if (exchange!=null && (exchange.assets.scene!=scene || exchange.active!="driver"))
      throw "Controller continuation needs this scene and its picked driver";
    var all:Array<String> = [];
    for (step in scene.missions[0].steps) {
      var selected=materia.project.SceneScrewInvocation.job(step.screw,scene.missions[0].steps);
      if (selected==null || jobs.exists(selected.screw)) throw "Cabinet fastening needs distinct actual screw jobs";
      jobs.set(selected.screw,selected);all.push(selected.screw);
    }
    this.initialJobs=initialJobs==null ? all : initialJobs.copy();
    requireSeated(resolve(this.initialJobs),scene,exchange);
    var prepared=physical==null ? CabinetPathPlanner.physicalData(scene) : physical;
    planner=exchange==null ? new CabinetPathPlanner(scene,prepared) : exchange.planner;
    var flange=metric(planner.state.worldConnector("arm/toolFlange","face"));
    flangeTtcp=flange.inverse().compose(tcp());
    contact=new CabinetDriverContact(scene,planner.state,absentScrew,prepared,
      exchange==null ? null : "arm/tool/tool/half",exchange==null ? null : exchange.worldPose);
    process=new ProcessScrewdriverHandoff(contact.driver,contact.outputs,dt -> {
      contact.armOwnsAxialMotion = !process.driveRequested();
      contact.step(dt);
    });
    runner=new ScrewdrivingRunner(new CabinetControllerMotion(this),process,() -> contact.present(job));
  }
  public function tcp():Transform3 {
    if (exchange!=null) return exchange.toolFrame();
    var at=scene.robotTools[0].contact;
    return metric(planner.state.worldConnector(at.occurrence,at.connector));
  }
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
  static function requireSeated(selected:Array<SceneScrew>,scene:SceneArtifact.SceneArtifactData,exchange:Null<CabinetToolExchange>):Void {
    // Validate the complete requested phase before native allocation or motion.
    for (candidate in selected) {
      if (exchange!=null) exchange.requireSeatedModule(candidate.clamped);
      else {
        var tree=[for (joint in materia.assembly.AssemblyDefinitionFlattener.flatten(scene.assemblyDefinition).joints)
          if (joint.child==candidate.clamped && joint.role==materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) joint];
        if (tree.length==0) throw 'Cabinet module ${candidate.clamped} is not seated';
      }
    }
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
      try contact.configure(job) catch (error:Dynamic)
        throw 'Configure ${job.screw} at ${planner.timeSeconds} planning / ${contact.h.simulation.simulationTime()} native seconds: $error';
      var presenter=exchange==null ? contact.metric(planner.state.worldPose(job.presenter)) : exchange.worldPose(job.presenter);
      var work=exchange==null ? contact.metric(planner.state.worldPose(job.frame)) : exchange.worldPose(job.frame);
      var plan=ScrewScenePlan.plan(job,presenter,work);
      try runner.run(plan) catch (error:Dynamic) throw 'Start ${job.screw} at ${planner.timeSeconds}: $error';
      var attached=false;
      for (_ in 0...30000) {
        if (!runner.running()) break;
        var clock=planner.timeSeconds;
        runner.update(CabinetDriverContact.DT,process.reading());
        if (planner.timeSeconds==clock) planner.wait(CabinetDriverContact.DT);
        var nativeTime=contact.h.simulation.simulationTime();
        var modeled=process.process!=null && process.reading().vacuum;
        try process.update(CabinetDriverContact.DT) catch (error:Dynamic)
          throw 'Screw ${job.screw} at ${planner.timeSeconds} planning / ${contact.h.simulation.simulationTime()} native seconds, feedback ${process.reading()}: $error';
        if (modeled) {
          if (contact.h.simulation.simulationTime()!=nativeTime) throw "Modeled tightening advanced native physics";
          modeledSeconds+=CabinetDriverContact.DT;
        }
        if (exchange!=null) exchange.observeScrews(contact);
        var result=runner.tighteningResult;
        if (!attached && result!=null && result.outcome==robotkit.tool.ScrewdriverContract.OK && !process.reading().vacuum) {
          var pose=contact.committedPose(job);
          planner.observeScrew(job.screw,pose);
          if (exchange!=null) exchange.attachScrew(job,pose);
          attached=true;
        }
      }
      if (!runner.completed() || !attached || runner.tighteningResult==null)
        throw 'Controller screw ${job.screw} failed: ${runner.failure()}';
      accepted.set(job.screw,true);results.push(cast runner.tighteningResult);
      if (completed!=null) completed({job:job,result:cast runner.tighteningResult,startedAt:startedAt,
        finishedAt:planner.timeSeconds,socketReleased:!process.reading().vacuum && contact.driver.carried()==null});
      Sys.println('Fastened ${job.screw} at ${planner.timeSeconds} planning seconds.');Sys.stdout().flush();
    }
    contact.resumeAfterProcess();contact.armOwnsAxialMotion=true;contact.step();planner.wait(CabinetDriverContact.DT);
  }
  static function metric(p:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3 return CabinetToolExchange.metric(p);
  public function dispose():Void contact.dispose();
}
