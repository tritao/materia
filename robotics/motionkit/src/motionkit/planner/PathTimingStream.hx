package motionkit.planner;

import MotionKitNative;
import TrajectoryCore;
import motionkit.path.PathTimeLaw;
import motionkit.trajectory.Trajectory;
import std.collections.ReadonlyArray;

enum TimingStreamStep {
  Waiting;
  Ready(preview:PathTimingPreview);
  Done;
}

/** Owned candidate. Peek for certification, then commit to transfer its result.
 * Discarding an uncommitted candidate disposes both its motion and distance map.
 */
@:allow(motionkit.planner.PathTimingStream) class PathTimingPreview implements std.Disposable {
  public final windowIndex:Int;
  /** Zero while a lazy producer has not reached its final window. */
  public final totalWindows:Int;
  public final isFinalWindow:Bool;
  public final firstSpan:Int;
  public final spanCount:Int;
  public final firstStage:Int;
  public final startDistance:Float;
  public final endDistance:Float;
  public final startSpeed:Float;
  public final endSpeed:Float;
  final stream:PathTimingStream;
  final token:Ownedmk_path_timing_preview_handle;
  var result:Null<TimedPath>;
  var disposed = false;

  function new(stream:PathTimingStream,
      token:Ownedmk_path_timing_preview_handle,
      progress:mk_path_timing_stream_progress,
      result:TimedPath) {
    this.stream = stream;
    this.token = token;
    this.result = result;
    windowIndex = progress.get_window_index();
    totalWindows = progress.get_total_windows();
    isFinalWindow = progress.get_final_window() != 0;
    firstSpan = progress.get_first_span();
    spanCount = progress.get_span_count();
    firstStage = progress.get_first_stage();
    startDistance = progress.get_start_s();
    endDistance = progress.get_end_s();
    startSpeed = progress.get_start_speed();
    endSpeed = progress.get_end_speed();
  }

  /** Borrowed until commitTiming transfers it, or dispose releases it. */
  public function peek():TimedPath {
    if (disposed || result == null) throw "Timing preview has been released";
    return result;
  }

  /** Retire stable raw timing into unpublished transform context. This never certifies execution. */
  public function commitTiming():TimedPath {
    var owned = peek();
    stream.commit(token.borrow());
    result = null;
    disposed = true;
    token.close();
    return owned;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    token.close();
    var owned = result;
    result = null;
    if (owned != null) {
      owned.releaseDistanceMap();
      owned.trajectory.dispose();
    }
  }
}

/** One planning worker's bounded native timing queue. Returned candidates own
 * their results independently of the source path and this stream's lifetime.
 */
@:allow(motionkit.path.NativeJointPath) @:allow(motionkit.planner.ToppraPathTiming) @:allow(motionkit.planner.PathTimingPreview) class PathTimingStream implements std.Disposable {
  final owner:Ownedmk_path_timing_stream_handle;
  final geometry:motionkit.path.NativeJointPath;
  final requireFeasible:Bool;
  var windowObserver:Null<(Int) -> Void> = null;
  var disposed = false;
  var started = false;
  var selectedJoints:Null<Array<Int>>;

  /** Select physical output joints while retaining all timing constraints, before the first step. */
  public function selectJoints(indices:Array<Int>):PathTimingStream {
    if (disposed || started) throw "Timing output joints must be configured before stepping";
    if (indices == null || indices.length == 0) throw "Timing output selection needs indices";
    for (index in indices) {
      if (index < 0) throw "Timing output joint index is negative";
    }
    selectedJoints = indices.copy();
    return this;
  }

  /** Shape one affine rest-to-rest distance domain before stepping. Source
   * history crosses artificial windows and retires with their revision tokens.
   * Internal authored stops need separate domains. Unsafe transformed caps or
   * exhausted context budgets refuse the candidate before retirement.
   */
  public function shapeDistance(impulses:motionkit.trajectory.ShaperImpulses,
      maxStages:Int,
      maxRefinementPasses:Int = 8):PathTimingStream {
    if (disposed || started) throw "Distance shaping must be configured before stepping";
    if (impulses == null || maxStages <= 0 || maxRefinementPasses <= 0
      || maxRefinementPasses > 64) {
      throw "Distance shaping needs impulses and a stage budget";
    }
    var status = MotionKitNative.mk_path_timing_stream_set_shaper(owner.borrow(),
      impulses.delays,
      impulses.amplitudes,
      maxStages,
      maxRefinementPasses);
    if (status != TrajectoryCoreConstants.MK_OK) throw 'path.timing.stream.shaper failed with MotionKit error $status';
    return this;
  }

  function new(owner:Ownedmk_path_timing_stream_handle,
      geometry:motionkit.path.NativeJointPath,
      requireFeasible:Bool = false) {
    this.owner = owner;
    this.geometry = geometry;
    this.requireFeasible = requireFeasible;
  }

  /** Capture the original geometry before this planning stream retires it.
   * This retains all timing rows, including virtual motor-space rows.
   */
  public function retainGeometry():motionkit.path.NativeJointPath {
    if (disposed) throw "Path timing stream has been disposed";
    return geometry.retain();
  }

  /** The physical output selection, distinct from retained virtual timing rows. */
  public function outputJoints():Null<ReadonlyArray<Int>> {
    if (disposed) throw "Path timing stream has been disposed";
    return selectedJoints;
  }

  public function step():TimingStreamStep {
    if (disposed) throw "Path timing stream has been disposed";
    var initial = !started;
    started = true;
    var created = MotionKitNative.mk_path_timing_stream_step(owner.borrow());
    if (created.status != TrajectoryCoreConstants.MK_OK && created.out_report.get_derivative()
      != 0) {
      throw '${requireFeasible ? "Refined process" : "Streamed path"} timing requires an adjustment: joint ${created.out_report.get_joint()}, derivative ${created.out_report.get_derivative()}, ${created.out_report.get_value()} > ${created.out_report.get_limit()}, sustainable feed scale ${created.out_report.get_sustainable_scale()}';
    }
    if (created.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'path.timing.stream.step failed with MotionKit error ${created.status}';
    }
    var observer = windowObserver;
    if (initial && observer != null) observer(created.out_progress.get_total_windows());
    switch created.out_progress.get_state() {
      case MotionKitNativeConstants.MK_TIMING_STREAM_WAITING:
        return Waiting;
      case MotionKitNativeConstants.MK_TIMING_STREAM_DONE:
        return Done;
      case MotionKitNativeConstants.MK_TIMING_STREAM_READY:
        var result:Null<TimedPath> = null;
        try {
          result = TimedPath.ownLaw(new PathTimeLaw([], created.out_law), new Trajectory(created.out_trajectory));
          if (selectedJoints != null) result = result.takeSelectedJoints(selectedJoints);
          return Ready(new PathTimingPreview(this, created.out_preview, created.out_progress, result));
        } catch (error:Exception) {
          created.out_preview.close();
          if (result != null) {
            result.releaseDistanceMap();
            result.trajectory.dispose();
          }
          throw error;
        }
      case _:
        throw "Native timing stream returned an unknown state";
    }
  }

  @:allow(motionkit.planner.PathTimingPreview) function commit(token:mk_path_timing_preview_handle):Void {
    if (disposed) throw "Path timing stream has been disposed";
    var status = MotionKitNative.mk_path_timing_stream_commit(owner.borrow(), token);
    if (status != TrajectoryCoreConstants.MK_OK) throw 'path.timing.stream.commit failed with MotionKit error $status';
  }

  /** Whole-path timing drains the same guarded stream and keeps every distance law. */
  public function drain():TimedPath {
    var series = new TimedPathSeries();
    try {
      var done = false;
      while (!done) {
        switch step() {
          case Waiting:
          case Done:
            done = true;
          case Ready(preview):
            var timed = preview.commitTiming();
            try series.append(timed, preview.startDistance, preview.endDistance, preview.firstStage);
            catch (error:Exception) {
              timed.releaseDistanceMap();
              timed.trajectory.dispose();
              throw error;
            }
        }
      }
      dispose();
      return series.finish();
    } catch (error:Exception) {
      dispose();
      series.dispose();
      throw error;
    }
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
    geometry.dispose();
  }
}
