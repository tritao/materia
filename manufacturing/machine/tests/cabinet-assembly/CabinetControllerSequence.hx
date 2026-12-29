import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.ScrewdrivingMotion;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.process.screwdriving.simulation.KinematicScrewdrivingMotion;
import materia.process.screwdriving.simulation.PlanningScrewdriver;
import materia.project.SceneArtifact;
import materia.spatial.Transform3;

typedef CabinetCompletedFastening = {
  job:SceneScrew, result:materia.process.screwdriving.ScrewdrivingRunner.TighteningResult,
  startedAt:Float, finishedAt:Float, socketReleased:Bool
};

private class CabinetControllerMotion implements ScrewdrivingMotion {
  final air:materia.process.screwdriving.simulation.JointScrewdrivingMotion;
  final contact:ScrewdrivingMotion;
  var active:ScrewdrivingMotion;
  var sample:(Transform3, Float) -> Void;
  public function new(final cell:CabinetControllerSequence) {
    air = cell.planner.motion([for (_ in 0...6) 1.0], () -> cell.job.screw, [for (_ in 0...6) 0.5], false,
      cell.flangeTtcp);
    final robot = CabinetPlanningRobot(cell.scene);
    sample = (pose, dt) -> {
      robot.setCoordinates(cell.planner.coordinates());
      final target = pose.compose(cell.flangeTtcp.inverse());
      final p = target.translation();
      final q = target.rotation();
      if (!robot.solveFlange(AssemblyFrame(p.x * 1000, p.y * 1000, p.z * 1000, q.x, q.y, q.z, q.w)))
        throw "Controller contact pose is outside actual arm reach";
      final actual = CabinetToolExchange.metric(robot.flange()).compose(cell.flangeTtcp);
      if (actual.translation().sub(pose.translation()).norm() > 0.000005
        || actual.rotation().angularDistance(pose.rotation()) > 0.00005) {
        throw "Independent CAD FK disagrees with the planning process target";
      }
      cell.planner.processCoordinates(robot.coordinates(), dt, cell.job.screw);
    };
    contact = KinematicScrewdrivingMotion(() -> cell.tcp(), sample, 0.05, 0.02, null, 0.00005);
    active = air;
  }
  public function move(pose:Transform3, isContact:Bool):Void {
    if (!isContact) cell.leavePickup();
    active = isContact ? contact : air;
    if (isContact) active.move(pose, true);
    else cell.planner.withCollisionChecks(() -> {
      active.move(pose, false);
      return true;
    });
  }
  public function feed(pose:Transform3, dt:Float):Void sample(pose, dt);
  public function update(dt:Float):Void {
    if (active == air) air.finishEdge();
    else active.update(dt);
  }
  public function completed():Bool return active.completed();
  public function failure():Null<String> return active.failure();
  public function synchronize():Void active.synchronize();
  public function stop():Void active.stop();
  public function stopped():Bool return active.stopped();
  public function resetAfterSafety():Void {
    air.resetAfterSafety();
    contact.resetAfterSafety();
  }
  public function abort():Void active.abort();
}

/** One canonical kinematic scene and shared process model, using the shared
 * runner through pickup, entry, process and attachment.
 * Can continue the actual tool-exchange owner without resetting its state.
 * The independent contact-placement campaign remains the seating physics gate.
 */
class CabinetControllerSequence implements std.Disposable {
  public final planner:CabinetPathPlanner;
  public static inline final DT = 0.05;
  public final results:Array<materia.process.screwdriving.ScrewdrivingRunner.TighteningResult> = [];
  public private(set) var job:SceneScrew;
  public private(set) var modeledSeconds = 0.0;
  public final scene:SceneArtifact.SceneArtifactData;
  public final flangeTtcp:Transform3;
  final absentScrew:Null<String>;
  var motion:Null<CabinetControllerMotion>;
  var plan:ScrewPlan;
  final process:PlanningScrewdriver;
  final rated:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver;
  var runner:Null<ScrewdrivingRunner>;
  final onCompleted:Null<(CabinetCompletedFastening) -> Void>;
  final jobs:Map<String, SceneScrew> = [];
  final initialJobs:Array<String>;
  final accepted:Map<String, Bool> = [];
  var failed = false;
  public function new(@:borrowed final exchange:CabinetToolExchange, ?absentScrew:String,
      ?onCompleted:(CabinetCompletedFastening) -> Void,
      ?initialJobs:Array<String>) {
    this.scene = exchange.assets.scene;
    this.onCompleted = onCompleted;
    this.absentScrew = absentScrew;
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Cabinet fastening needs its authored mission";
    final all:Array<String> = [];
    for (step in missions[0].steps) {
      final selected = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (selected == null || jobs.exists(selected.screw)) throw "Cabinet fastening needs distinct actual screw jobs";
      jobs.set(selected.screw, selected);
      all.push(selected.screw);
    }
    this.initialJobs = initialJobs?.copy() ?? all;
    final initialSelected:Array<SceneScrew> = [];
    final seenInit:Map<String, Bool> = [];
    if (this.initialJobs.length == 0) throw "Fastening phase needs explicit nonempty screw identities";
    for (id in this.initialJobs) {
      final bound = jobs.get(id);
      if (bound == null || bound.screw != id
        || seenInit.exists(id)) {
        throw "Unknown, repeated or already accepted phase screw: " + id;
      }
      seenInit.set(id, true);
      initialSelected.push(bound);
    }
    requireSeated(initialSelected, scene, exchange);
    if (exchange.active != "driver") throw "Controller continuation needs its picked driver";
    if (absentScrew != null && !jobs.exists(absentScrew)) throw "Missing screw must name a supplied occurrence";
    planner = exchange.planner;
    final flange = metric(planner.state.worldConnector("arm/toolFlange", "face"));
    flangeTtcp = flange.inverse().compose(exchange.toolFrame());
    final tools = scene.robotTools;
    if (tools == null || tools.length == 0) throw "Cabinet fastening needs its robot tool";
    final screwdriver = ScrewdrivingArtifact.screwdriver(tools[0]);
    if (screwdriver == null) throw "Cabinet fastening needs its screwdriver capacity";
    rated = screwdriver;
    job = initialSelected[0];
    final presenter = job.presenter;
    if (presenter == null) throw "Cabinet fastening job needs its named presenter";
    plan = ScrewScenePlan.plan(job, exchange.worldPose(presenter), exchange.worldPose(job.frame));
    process = PlanningScrewdriver({
      strokeMm: rated.strokeMm,
      maxSpeed: rated.maxSpeed,
      maxTorque: rated.maxTorque,
      springRate: rated.springRate
    });
    motion = CabinetControllerMotion(this);
    runner = ScrewdrivingRunner(motion, process, () -> present(job.screw), null, null,
      _ -> exchange.engageScrew(job));
  }
  public function leavePickup():Void {
    if (exchange.cell.parent(job.screw) == rated.bitMember) exchange.leavePickup(job);
  }
  public function tcp():Transform3 return exchange.toolFrame();
  public function present(id:String):Bool return id != absentScrew && exchange.cell.parent(id) == null;
  public function attached(job:SceneScrew):Bool return accepted.exists(job.screw)
    && exchange.cell.parent(job.screw) == job.frame;
  function resolve(ids:Array<String>):Array<SceneScrew> {
    if (ids == null || ids.length == 0) throw "Fastening phase needs explicit nonempty screw identities";
    final seen:Map<String, Bool> = [];
    final selected:Array<SceneScrew> = [];
    for (id in ids) {
      final bound = jobs.get(id);
      if (bound == null || bound.screw != id || seen.exists(id)
        || accepted.exists(id)) {
        throw "Unknown, repeated or already accepted phase screw: " + id;
      }
      seen.set(id, true);
      selected.push(bound);
    }
    return selected;
  }
  static function requireSeated(selected:Array<SceneScrew>, _scene:SceneArtifact.SceneArtifactData,
      exchange:CabinetToolExchange):Void {
    for (candidate in selected) exchange.requireSeatedModule(candidate.clamped);
  }
  public function run():Void runJobs(initialJobs);
  /** Execute an explicit phase on this persistent runner/contact scene. Later
   * unseated jobs are not preconditions; accepted screws can never run twice.
   * The optional recipe guard is checked for every job before phase motion.
   */
  public function runJobs(ids:Array<String>, ?validate:(SceneScrew) -> Void,
      ?completed:(CabinetCompletedFastening) -> Void):Void {
    if (failed) throw "Failed fastening sequence needs explicit recovery before reuse";
    if (exchange != null && exchange.active != "driver") throw "Fastening phase requires the picked driver";
    final selectedJobs = resolve(ids);
    requireSeated(selectedJobs, scene, exchange);
    if (validate != null) {
      for (selected in selectedJobs) validate(selected);
    }
    try execute(selectedJobs, completed ?? onCompleted) catch (error:Exception) {
      failed = true;
      throw error;
    }
  }
  function execute(selectedJobs:Array<SceneScrew>, completed:Null<(CabinetCompletedFastening) -> Void>):Void {
    final m = motion;
    final r = runner;
    if (m == null || r == null) throw "Fastening sequence was not initialized";
    final activeMotion = m;
    final activeRunner = r;
    for (selected in selectedJobs) {
      job = selected;
      final startedAt = planner.timeSeconds;
      final presenter = job.presenter;
      if (presenter == null) throw "Cabinet fastening job needs its named presenter";
      plan = ScrewScenePlan.plan(job, exchange.worldPose(presenter), exchange.worldPose(job.frame));
      process.configure({slot: job.slot, program: plan.program, joint: ScrewScenePlan.joint(job, rated.springRate),
        present: () -> present(job.screw), pickup: () -> exchange.pickupScrew(job),
        geometry: () -> {
          final actual = exchange.worldPose(job.screw).compose(ScrewScenePlan.frame(job.socket));
          final error = plan.entry.inverse().compose(actual);
          return TighteningInput(screwPresent: exchange.cell.parent(job.screw) == rated.bitMember,
            vacuum: true,
            start: false,
            angle: 0,
            strokeMm: plan.strokeMm,
            radialErrorMm: Math.sqrt(error.translation().x * error.translation().x + error.translation().y
            * error.translation().y) * 1000,
            axialErrorMm: Math.abs(error.translation().z) * 1000,
            axisAngle: error.rotation().angularDistance(materia.spatial.Quat.identity()),
            damagedLeadIn: false);
        }, engage: () -> exchange.requireEngagedScrew(job),
          advance: (advance, dt) -> {
        if (!Math.isFinite(advance) || advance < 0
          || advance > plan.runDownMm) {
          throw "Modeled feed exceeds its named CAD rundown";
        }
        activeMotion.feed(ScrewPlan.along(plan.entry, advance / 1000), dt);
      },
        retain: () -> exchange.attachScrew(job, exchange.worldPose(job.screw))});
      exchange.prepareScrew(job);
      planner.withCollisionChecks(() -> {
        activeRunner.run(plan);
        for (_ in 0...30000) {
          if (!activeRunner.running()) break;
          final clock = planner.timeSeconds;
          activeRunner.update(DT, process.reading());
          if (planner.timeSeconds == clock) {
            if (process.process != null && process.reading().vacuum) modeledSeconds += DT;
            process.update(DT);
            if (planner.timeSeconds == clock) planner.wait(DT);
          }
        }
        return true;
      });
      if (!activeRunner.completed() || exchange.cell.parent(job.screw) != job.frame
        || activeRunner.tighteningResult == null) {
        throw 'Controller screw ${job.screw} failed: ${activeRunner.failure()}';
      }
      accepted.set(job.screw, true);
      results.push(activeRunner.tighteningResult);
      exchange.finishScrew(job);
      if (completed != null) {
        completed({
          job: job,
          result: activeRunner.tighteningResult ?? throw Exception("Missing tightening result"),
          startedAt: startedAt,
          finishedAt: planner.timeSeconds,
          socketReleased: !process.reading().vacuum
        });
      }
      println('Fastened ${job.screw} at ${planner.timeSeconds} planning seconds.');
    }
  }
  static function metric(p:AssemblyFrame):Transform3 return CabinetToolExchange.metric(p);
  public function dispose():Void {}
}
