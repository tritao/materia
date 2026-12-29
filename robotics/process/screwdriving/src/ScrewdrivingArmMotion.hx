package materia.process.screwdriving;

import materia.motion.path.OrientationPolicy;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.spatial.Transform3;

/** Executes checked position programs with a TCP at the uncompressed bit. */
class ScrewdrivingArmMotion implements ScrewdrivingMotion {
  /** A mission may pin one arm configuration through pickup, driving and retract. */
  public var configuration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
  final prepareTravel:Null<() -> Null<String>>;
  public function new(public final motion:ManipulatorMotion,
      final travelSpeed:Float = 0.08,
      final contactSpeed:Float = 0.01,
      ?prepareTravel:() -> Null<String>) {
    if (motion == null || !Math.isFinite(travelSpeed) || travelSpeed <= 0 || !Math.isFinite(contactSpeed)
      || contactSpeed <= 0) {
      throw "Screwdriving arm motion needs checked motion and positive speeds";
    }
    this.prepareTravel = prepareTravel;
  }
  var pending:Null<Transform3> = null;
  var waiting = 0.0;
  var waitProblem:Null<String> = null;
  public function move(target:Transform3, contact:Bool):Void {
    startMove(target, contact);
  }
  function startMove(target:Transform3, contact:Bool):Void {
    final pose = target;
    final prepare = prepareTravel;
    if (!contact && prepare != null) {
      final problem = prepare();
      if (problem != null) {
        pending = target;
        waitProblem = problem;
        return;
      }
      pending = null;
      waiting = 0;
      motion.run(MotionProgram([MotionOp.MoveJ(materia.motion.program.MoveTarget.PoseTarget(pose,
        motion.compiler.frameId, null),
        materia.motion.MotionOptions(0.4, 0, 0, true),
        Blend.ExactStop)],
        configuration));
      return;
    }
    motion.run(MotionProgram([MotionOp.MoveL(target,
      motion.compiler.frameId,
      contact ? contactSpeed : travelSpeed,
      Blend.ExactStop,
      contact ? OrientationPolicy.FreeAboutTool : OrientationPolicy.Interpolated)],
      configuration));
  }
  public function update(durationSeconds:Float):Void {
    motion.update(durationSeconds);
    final target = pending;
    if (target != null && motion.failure == null) {
      waiting += durationSeconds;
      if (waiting > 2) throw 'Lost-screw escape clearance did not become available: $waitProblem';
      move(target, false);
    }
  }
  public function completed():Bool return pending == null && motion.completed;
  public function failure():Null<String> return motion.failure;
  public function synchronize():Void {
    if (!(switch (motion.sessionState()) {
      case materia.motion.robot.SessionState.Idle: true;
      default: false;
    })) {
      throw "Screwdriving arm can only synchronize after motion reaches rest";
    }
    motion.reset();
  }
  public function stop():Void {
    pending = null;
    waiting = 0;
    motion.stop();
  }
  public function stopped():Bool return motion.failure == null
    && (switch (motion.sessionState()) {
      case materia.motion.robot.SessionState.Idle: true;
      default: false;
    });
  public function resetAfterSafety():Void {
    // The cancelled skill has not polled its outstanding stop acknowledgement.
    // Observe it before resetting; this never advances the physical simulation.
    if (!(switch (motion.sessionState()) {
      case materia.motion.robot.SessionState.Idle: true;
      default: false;
    })) {
      motion.update(0.000001);
    }
    motion.reset();
    if (!(switch (motion.sessionState()) {
      case materia.motion.robot.SessionState.Idle: true;
      default: false;
    })) {
      throw "Screw resume needs a stopped, reset motion session";
    }
  }
  public function abort():Void {
    pending = null;
    waiting = 0;
    motion.abort();
  }
}
