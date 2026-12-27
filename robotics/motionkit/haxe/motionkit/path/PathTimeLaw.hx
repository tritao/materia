package motionkit.path;

import TrajectoryCore;
import MotionKitNative;
import motionkit.planner.BindingConstraint;
import motionkit.planner.BindingConstraint.BindingConstraintKind;
import motionkit.trajectory.ShaperImpulses;

/** One distance Taylor polynomial, with derivatives at its start in seconds. */
class PathTimeStage {
  public final startNs:Int64;
  public final durationNs:Int64;
  public final startDistance:Float;
  public final speed:Float;
  public final acceleration:Float;
  public final jerk:Float;
  public final snap:Float;
  public final crackle:Float;

  public function new(startNs:Int64,
      durationNs:Int64,
      startDistance:Float,
      speed:Float,
      acceleration:Float,
      jerk:Float,
      snap:Float,
      crackle:Float) {
    this.startNs = startNs;
    this.durationNs = durationNs;
    this.startDistance = startDistance;
    this.speed = speed;
    this.acceleration = acceleration;
    this.jerk = jerk;
    this.snap = snap;
    this.crackle = crackle;
  }
}

/** Native piecewise-polynomial distance law. */
class PathTimeLaw implements std.Disposable {
  final owner:Ownedmk_time_law_handle;
  var disposed:Bool = false;

  /** Independent scalar coefficients for progress/event remapping after a
   * Held restart. Geometry and certificate ownership stay with the plan.
   */
  public function copyTrajectory():motionkit.trajectory.Trajectory {
    var copied = MotionKitNative.mk_time_law_copy_trajectory(borrow());
    if (copied.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.copyTrajectory failed with MotionKit error ${copied.status}';
    }
    return new motionkit.trajectory.Trajectory(copied.out_trajectory);
  }

  /** A separate owned, rest-to-rest distance law, including the shaping tail.
      The caller lowers it on the same path and certifies position-dependent
      feed and drive limits. A stream must carry delayed source context rather
      than applying this whole-domain operation independently per window. */
  public function shaped(impulses:ShaperImpulses, maxStages:Int):PathTimeLaw {
    if (impulses == null || maxStages <= 0) throw "Path shaping needs impulses and a positive stage budget";
    var created = MotionKitNative.mk_shape_time_law(borrow(), impulses.delays, impulses.amplitudes, maxStages);
    if (created.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.shape failed with MotionKit error ${created.status}';
    }
    return new PathTimeLaw([], created.out_law);
  }

  /** A normal 1-DOF Ruckig result expressed as the scalar source clock.
   * Reject higher-order clocks rather than expanding degree-25 compositions.
   */
  public static function fromTrajectory(clock:motionkit.trajectory.Trajectory):PathTimeLaw {
    if (clock == null || clock.jointCount() != 1) throw "A scalar source clock needs one joint";
    var stages:Array<PathTimeStage> = [];
    for (segment in clock.segments()) {
      var c = segment.coefficients[0];
      for (k in 4...c.length) {
        if (c[k] != 0) throw "Source clock phases must be cubic";
      }
      stages.push(new PathTimeStage(segment.timeFromStartNs,
        segment.durationNs,
        c[0],
        c.length > 1 ? c[1] : 0,
        c.length > 2 ? 2 * c[2] : 0,
        c.length > 3 ? 6 * c[3] : 0,
        0,
        0));
    }
    return new PathTimeLaw(stages);
  }

  public function new(stages:Null<Array<PathTimeStage>>, ?nativeOwner:Ownedmk_time_law_handle) {
    if (nativeOwner != null) {
      owner = nativeOwner;
    } else {
      if (stages == null || stages.length == 0) throw "Time law needs stages";
      var native:Array<mk_time_stage> = [];
      for (stage in stages) {
        var value = new mk_time_stage();
        value.set_struct_size(mk_time_stage.byteSize());
        value.set_start_ns(stage.startNs);
        value.set_duration_ns(stage.durationNs);
        value.set_start_s(stage.startDistance);
        value.set_speed(stage.speed);
        value.set_acceleration(stage.acceleration);
        value.set_jerk(stage.jerk);
        value.set_snap(stage.snap);
        value.set_crackle(stage.crackle);
        native.push(value);
      }
      var created = MotionKitNative.mk_time_law_create(native);
      if (created.status
        != TrajectoryCoreConstants.MK_OK) {
        throw 'timeLaw.create failed with MotionKit error ${created.status}';
      }
      owner = created.out_law;
    }
  }

  public function bindingConstraints():Array<BindingConstraint> {
    var result = MotionKitNative.mk_time_law_binding_count(borrow());
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.bindingCount failed with MotionKit error ${result.status}';
    }
    var bindings:Array<BindingConstraint> = [];
    for (index in 0...result.out_count) {
      var native = new mk_timing_binding();
      native.set_struct_size(mk_timing_binding.byteSize());
      var status = MotionKitNative.mk_time_law_get_binding(borrow(), index, native);
      if (status != TrajectoryCoreConstants.MK_OK) throw 'timeLaw.binding failed with MotionKit error $status';
      var kind = switch native.get_kind() {
        case MotionKitNativeConstants.MK_TIMING_BINDING_JOINT_VELOCITY:
          BindingConstraintKind.JointVelocity;
        case MotionKitNativeConstants.MK_TIMING_BINDING_JOINT_ACCELERATION:
          BindingConstraintKind.JointAcceleration;
        case MotionKitNativeConstants.MK_TIMING_BINDING_JOINT_JERK:
          BindingConstraintKind.JointJerk;
        case _:
          BindingConstraintKind.SpeedCap;
      };
      bindings.push(new BindingConstraint(native.get_stage_index(),
        native.get_kind() == MotionKitNativeConstants.MK_TIMING_BINDING_FEED_CAP ? -1 : native.get_joint(),
        kind,
        native.get_limit()));
    }
    return bindings;
  }

  public function distanceToTime(distance:Float):Float {
    var result = MotionKitNative.mk_path_distance_to_time(borrow(), distance);
    if (result.status != TrajectoryCoreConstants.MK_OK) {
      var bounds = result.status == TrajectoryCoreConstants.MK_ERROR_INVALID_ARGUMENT ? timesToDistances([-1e12,
        1e12]) : [];
      throw 'timeLaw.distanceToTime failed with MotionKit error ${result.status}: distance $distance, domain $bounds';
    }
    return result.out_seconds;
  }

  /**
   * Path distance reached at each time (seconds from the law's epoch): the inverse of `distanceToTime`,
   * evaluated in closed form. Times outside the law clamp to its first and last distance.
   */
  public function timesToDistances(seconds:Array<Float>):Array<Float> {
    if (seconds.length == 0) return [];
    var result = MotionKitNative.mk_path_times_to_distances(borrow(), seconds);
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.timesToDistances failed with MotionKit error ${result.status}';
    }
    return result.out_distances;
  }

  public function retainGeometry():Null<NativeJointPath> {
    var result = MotionKitNative.mk_time_law_retain_geometry(borrow());
    if (result.status == TrajectoryCoreConstants.MK_ERROR_UNSUPPORTED) return null;
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.geometry failed with MotionKit error ${result.status}';
    }
    return new NativeJointPath(null, result.out_path);
  }

  /** Capture immutable affine controls and raw shaping history, if this law
   * was published by affine jerk timing. Manually constructed/TOPP-RA laws
   * have no affine preparation and return null.
   */
  public function retainSource():Null<motionkit.planner.PathTimingSource> {
    var result = MotionKitNative.mk_time_law_source_info(borrow());
    if (result.status == TrajectoryCoreConstants.MK_ERROR_UNSUPPORTED) return null;
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.source failed with MotionKit error ${result.status}';
    }
    var retained = retain();
    try return new motionkit.planner.PathTimingSource(retained, result.out_info);
    catch (error:Exception) {
      retained.dispose();
      throw error;
    }
  }

  /** Independent ownership of immutable clock values; lazy diagnostics remain shared. */
  public function retain():PathTimeLaw {
    var retained = MotionKitNative.mk_time_law_retain(borrow());
    if (retained.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'timeLaw.retain failed with MotionKit error ${retained.status}';
    }
    return new PathTimeLaw([], retained.out_retained);
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }

  public function borrow():mk_time_law_handle {
    if (disposed) throw "Time law has been disposed";
    return owner.borrow();
  }
}
