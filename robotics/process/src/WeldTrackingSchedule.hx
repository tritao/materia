package materia.process;

import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.TimedPath;
import materia.motion.robot.ProgramCompiler;
import materia.process.WeldPathProblem.WeldPathPhase;
import materia.process.WeldTrackingMotion.WeldTrackingReference;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Vec3;

private struct TrackingStage {
  public final timed:TimedPath;
  public final startTime:Float;
  public final startDistance:Float;
  public final path:JointPathSamples;
}

/** Retains MotionKit's timing of the checked weld sections, including their
 * exact stops. Live transverse correction never replaces this distance law. */
class WeldTrackingSchedule implements std.Disposable {
  final stages:Array<TrackingStage> = [];
  public final durationSeconds:Float;
  public final startDistance:Float;
  public final endDistance:Float;
  var disposed = false;

  public function new(problem:WeldPathProblem, curves:Array<JointPathSamples>, compiler:ProgramCompiler,
      final arm:Manipulator) {
    startDistance = problem.startDistance;
    endDistance = problem.fullSeamLength;
    var time = 0.0;
    var distance = startDistance;
    try {
      for (index in 0...problem.sections.length) {
        if (problem.phases[index] == WeldPathPhase.Weld) {
          final curve = curves[index];
          final section = problem.sections[index];
          final caps:Array<Float> = [];
          for (span in 0...(curve.s.length - 1)) {
            final midpoint = (curve.s[span] + curve.s[span + 1]) / 2;
            var offset = 0.0;
            var cap = problem.plan.parameters.travelSpeed;
            for (primitive in section.primitives) {
              if (midpoint <= offset + primitive.length()) {
                cap = Math.min(cap, primitive.speedLimit());
                break;
              }
              offset += primitive.length();
            }
            caps.push(cap);
          }
          final limits = PathTimingLimits(compiler.maxVelocity, compiler.maxAcceleration, caps,
            {requireFeasiblePath: true});
          final motors = compiler.motorSpace;
          final timed = motors?.time(compiler.timing, curve, limits) ?? compiler.timing.time(curve, limits);
          if (!timed.hasDirectInverse()) {
            timed.releaseDistanceMap();
            timed.trajectory.dispose();
            throw "Tracked welding requires an invertible checked distance law";
          }
          stages.push(TrackingStage(timed:, startTime: time, startDistance: distance, path: curve));
          time += timed.trajectory.durationSeconds();
          distance += section.length();
        }
      }
      if (stages.length == 0 || Math.abs(distance - endDistance) > 1e-8)
        throw "Tracked timing does not cover the checked weld";
    } catch (error:Exception) {
      for (stage in stages) {
        stage.timed.releaseDistanceMap();
        stage.timed.trajectory.dispose();
      }
      disposed = true;
      throw error;
    }
    durationSeconds = time;
  }

  function stageAt(seconds:Float):TrackingStage {
    if (disposed || !Math.isFinite(seconds)) throw "Invalid tracked timing sample";
    for (stage in stages) {
      if (seconds <= stage.startTime + stage.timed.trajectory.durationSeconds()) return stage;
    }
    return stages[stages.length - 1];
  }

  public function distanceAt(seconds:Float):Float {
    final stage = stageAt(seconds);
    final local = Math.max(0.0, Math.min(stage.timed.trajectory.durationSeconds(), seconds - stage.startTime));
    return stage.startDistance + stage.timed.timesToDistances([local])[0] - stage.path.start();
  }

  public function referenceAt(seconds:Float):WeldTrackingReference {
    final stage = stageAt(seconds);
    final local = Math.max(0.0, Math.min(stage.timed.trajectory.durationSeconds(), seconds - stage.startTime));
    final state = stage.timed.trajectory.evaluate(local);
    final q = state.positions;
    final jacobian = arm.tcpJacobian(q);
    final twist = [for (_ in 0...6) 0.0];
    if (seconds > 0 && seconds < durationSeconds) {
      for (axis in 0...6) {
        for (joint in 0...q.length)
          twist[axis] += jacobian[axis * q.length + joint] * state.velocities[joint];
      }
    }
    return WeldTrackingReference(pose: arm.tcpPose(q),
      linear: Vec3(twist[0], twist[1], twist[2]),
      angular: Vec3(twist[3], twist[4], twist[5]));
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (stage in stages) {
      stage.timed.releaseDistanceMap();
      stage.timed.trajectory.dispose();
    }
  }
}
