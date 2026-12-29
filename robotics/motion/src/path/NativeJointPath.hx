package materia.motion.path;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.trajectory.Trajectory;
import std.Int64;

/** Native C2 joint path. Owns the path handle and lowers against a time law. */
class NativeJointPath implements std.Disposable {
  final owner:Ownedmk_path_handle;
  var disposed:Bool = false;

  public function new(samples:Null<JointPathSamples>, ?nativeOwner:Ownedmk_path_handle) {
    if (nativeOwner != null) {
      owner = nativeOwner;
    } else {
      if (samples == null) throw "Native joint path requires samples";
      if (samples.jointCount
        > TrajectoryCoreConstants.MK_MAX_JOINTS) {
        throw "Native joint path exceeds the joint limit";
      }
      final profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
        == "1";
      final began = profile ? std.time.Clock.unixTime() : 0.0;
      final cpuBegan = profile ? std.time.Clock.processCpuTime() : 0.0;
      final native:Array<mk_path_sample> = [];
      for (index in 0...samples.s.length) {
        final sample = new mk_path_sample();
        sample.set_struct_size(mk_path_sample.byteSize());
        sample.set_s(samples.s[index]);
        sample.set_joint_count(samples.jointCount);
        final piece = index < samples.pieces.length ? samples.pieces[index] : null;
        sample.set_piece_id(piece?.id ?? 0);
        sample.set_angular_rate(piece?.angularRate ?? 0.0);
        for (joint in 0...samples.jointCount) {
          sample.set_position(joint, samples.q[index][joint]);
          sample.set_first(joint, samples.qPrime[index][joint]);
          sample.set_second(joint, samples.qDoublePrime[index][joint]);
          sample.set_second_before(joint, samples.qDoublePrimeBefore[index][joint]);
        }
        native.push(sample);
      }
      final created = MotionKitNative.mk_path_create(native);
      check(created.status, "path.create");
      owner = created.out_path;
      if (profile) {
        println("PROCESS_PATH_STAGE "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("stage", std.json.JsonValue.Text("haxe_native_path_transfer")),
            std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
            std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(std.time.Clock.processCpuTime() - cpuBegan))
          ]))));
      }
    }
  }

  /** Independent ownership of the immutable geometry, including across workers. */
  public function retain():NativeJointPath {
    if (disposed) throw "Native joint path has been disposed";
    final retained = MotionKitNative.mk_path_retain(owner.borrow());
    check(retained.status, "path.retain");
    return NativeJointPath(null, retained.out_retained);
  }

  public function lower(law:PathTimeLaw, tolerance:Float):Trajectory {
    if (disposed) throw "Native joint path has been disposed";
    if (law == null) throw "Native joint path needs a time law";
    final created = MotionKitNative.mk_path_lower(owner.borrow(), law.borrow(), tolerance);
    check(created.status, "path.lower");
    return Trajectory(created.out_trajectory);
  }

  /** Stop a retained affine publication using its generating controls and
   * delayed raw source. Native admission includes the original feed/physical
   * rows and interpolation budgets; normal compiler/task/device checks remain.
   */
  public function stop(law:PathTimeLaw, anchorNs:Int64, maxPathSpans:Int,
      maxStages:Int):materia.motion.planner.TimedPath {
    if (disposed) throw "Native joint path has been disposed";
    if (law == null
      || maxPathSpans <= 0 || maxStages <= 0) {
      throw "Path stop needs source ownership and positive budgets";
    }
    final created = MotionKitNative.mk_path_stop(owner.borrow(), law.borrow(), anchorNs, maxPathSpans, maxStages);
    check(created.status, "path.stop");
    return materia.motion.planner.TimedPath.ownLaw(PathTimeLaw([], created.out_law),
      Trajectory(created.out_trajectory));
  }

  /** Prepare an unpublished rest-to-rest suffix on the original geometry.
   * Physical rest and completed filter tails must be observed before execution;
   * the normal compiler, revision admission and device path still apply.
   */
  public function prepareResumeStream(stoppedLaw:PathTimeLaw,
      feedRatio:Float,
      maxPathSpans:Int,
      maxPendingWindows:Int,
      maxStages:Int,
      maxRefinementPasses:Int):materia.motion.planner.PathTimingStream {
    if (disposed) throw "Native joint path has been disposed";
    if (stoppedLaw == null || maxPathSpans <= 0 || maxPendingWindows <= 0 || maxStages <= 0
      || maxRefinementPasses <= 0) {
      throw "Path resume requires stopped source ownership and positive budgets";
    }
    final created = MotionKitNative.mk_path_resume_stream(owner.borrow(),
      stoppedLaw.borrow(),
      feedRatio,
      maxPathSpans,
      maxPendingWindows,
      maxStages,
      maxRefinementPasses);
    check(created.status, "path.resume.stream.prepare");
    var geometry:Null<NativeJointPath> = null;
    try {
      geometry = retain();
      return materia.motion.planner.PathTimingStream(created.out_stream, geometry, true);
    } catch (error:Exception) {
      geometry?.dispose();
      created.out_stream.close();
      throw error;
    }
  }

  /** Replan the remaining affine timing from a retained moving raw state.
   * The first bounded publication must still pass ordinary compiler checks and
   * future-anchor/revision admission; preparing this stream changes no device.
   * Native preparation currently refuses nonlinear scalar-shaped geometry.
   */
  public function prepareRetimeStream(law:PathTimeLaw,
      anchorNs:Int64,
      feedRatio:Float,
      maxPathSpans:Int,
      maxPendingWindows:Int,
      maxStages:Int):materia.motion.planner.PathTimingStream {
    if (disposed) throw "Native joint path has been disposed";
    if (law == null || Int64.compare(anchorNs,
      Int64.ofInt(0)) < 0 || !Math.isFinite(feedRatio) || feedRatio <= 0 || maxPathSpans <= 0 || maxPendingWindows <= 0
      || maxStages <= 0) {
      throw "Moving path revision requires a retained source clock and positive budgets";
    }
    final created = MotionKitNative.mk_path_retime_stream(owner.borrow(),
      law.borrow(),
      anchorNs,
      feedRatio,
      maxPathSpans,
      maxPendingWindows,
      maxStages);
    check(created.status, "path.retime.stream.prepare");
    var geometry:Null<NativeJointPath> = null;
    try {
      geometry = retain();
      return materia.motion.planner.PathTimingStream(created.out_stream, geometry, true);
    } catch (error:Exception) {
      geometry?.dispose();
      created.out_stream.close();
      throw error;
    }
  }

  /** Snapshot into a bounded queue. The caller owns certification/publication. */
  public function prepareTimingStream(limits:PathTimingLimits,
      loweringTolerances:Array<Float>,
      maxPendingWindows:Int,
      method:Int = 0):materia.motion.planner.PathTimingStream {
    if (disposed) throw "Native joint path has been disposed";
    if (maxPendingWindows <= 0) throw "Timing stream needs a positive pending-window budget";
    final request = new mk_limits();
    request.set_struct_size(mk_limits.byteSize());
    request.set_joint_count(limits.maxVelocity.length);
    final clock = limits.clockAdmission;
    if (clock != null) {
      request.set_executor_time_resolution_ns(clock.resolutionNs);
      request.set_jerk_clock_step_window_ns(clock.windowNs);
      for (joint in 0...clock.jointCount) {
        final row = clock.coordinate(joint);
        if (row != null) request.set_acceleration_step_allocation(joint, row.accelerationStep);
      }
    }
    for (joint in 0...limits.maxVelocity.length) {
      request.set_derivative_claimed(joint, limits.maxJerk.length == 0 ? 3 : 7);
      request.set_max_velocity(joint, limits.maxVelocity[joint]);
      request.set_max_acceleration(joint, limits.maxAcceleration[joint]);
      if (limits.maxJerk.length != 0) request.set_max_jerk(joint, limits.maxJerk[joint]);
      final bound = limits.positionBounds[joint];
      if (Math.isFinite(bound.lower)) {
        request.set_position_claimed(joint, 1);
        request.set_position_lower(joint, bound.lower);
        request.set_position_upper(joint, bound.upper);
      }
    }
    final clockReserve = limits.clockReserve;
    final controlled = clockReserve?.nativeValue();
    final created = MotionKitNative.mk_path_timing_stream_create(owner.borrow(),
      request,
      method,
      limits.speedCaps,
      limits.startPathSpeed,
      limits.endPathSpeed,
      loweringTolerances,
      limits.requireFeasiblePath ? 1 : 0,
      maxPendingWindows,
      controlled);
    check(created.status, "path.timing.stream.prepare");
    var geometry:Null<NativeJointPath> = null;
    try {
      geometry = retain();
      return materia.motion.planner.PathTimingStream(created.out_stream, geometry, limits.requireFeasiblePath);
    } catch (error:Exception) {
      geometry?.dispose();
      created.out_stream.close();
      throw error;
    }
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }

  static function check(status:Int, operation:String):Void {
    if (status != TrajectoryCoreConstants.MK_OK) throw '$operation failed with MotionKit error $status';
  }
}
