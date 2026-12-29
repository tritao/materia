package materia.motion.trajectory;

import materia.trajectory.validation.ValidationGuarantee;
import std.text.StringBuilder;

import TrajectoryCore;

/** Measured clearance timing and margin for a collision validation record. */
typedef CollisionClearance = {
  distance:Float,
  required:Float,
  timeSeconds:Float,
  resolutionNs:Int64
}

/** Named body pair and segment span for a collision validation record. */
typedef CollisionPairInput = {
  segmentStart:Float,
  segmentEnd:Float,
  nameA:String,
  nameB:String,
  ?objectA:Int,
  ?objectB:Int
}

/** Quantitative limits and margins for a single validation check. */
typedef ValidationCheckBounds = {
  value:Float,
  timeSeconds:Float,
  limit:Float,
  margin:Float,
  tolerance:Float,
  resolutionNs:Int64
}

/** Snapshot of native extrema and their claimed limits. */
class ValidationReport {
  public final modelRevision:Int64;
  public final calibrationRevision:Int64;
  public final trajectoryRevision:Int64;
  public final executorTimeResolutionNs:Int64;
  public final checks:Array<ValidationCheck>;
  public final unresolvedAssumptions:Array<String>;
  public final unresolvedAssumptionCount:Int;
  /** Clearance against the cell (planner-owned; see `setCollision`). */
  public private(set) var collision:ValidationCheck;
  /** The pair and segment the clearance check names. */
  public private(set) var collisionPair:CollisionPairRecord;

  public function new(final native:mk_validation_report) {
    modelRevision = native.get_model_revision();
    calibrationRevision = native.get_calibration_revision();
    trajectoryRevision = native.get_trajectory_revision();
    executorTimeResolutionNs = native.get_executor_time_resolution_ns();
    unresolvedAssumptionCount = native.get_assumption_count();
    unresolvedAssumptions = [];
    for (index in 0...unresolvedAssumptionCount) {
      final assumption = native.get_assumptions(index);
      final text = StringBuilder();
      for (letter in 0...TrajectoryCoreConstants.MK_ASSUMPTION_LENGTH) {
        final code = assumption.get_text(letter);
        if (code == 0) break;
        text.appendChar(code);
      }
      unresolvedAssumptions.push(text.toString());
    }
    checks = [];
    for (index in 0...TrajectoryCoreConstants.MK_CHECK_COUNT) {
      final check = native.get_checks(index);
      checks.push(ValidationCheck.fromNative(check));
    }
    collision = ValidationCheck.fromNative(native.get_collision());
    collisionPair = CollisionPairRecord.fromNative(native.get_collision_pair());
  }

  /**
   * Records the planner's clearance check (COLLISION.md CL4b): a continuous
   * bound (`MK_CHECK_METHOD_BOUND`, zero resolution) or a sampled check, the
   * distance and required clearance of the named pair, when, and over which
   * segment. Object ids are -1 when the world names bodies only.
   */
  public function setCollision(status:Int,
      method:Int,
      clearance:CollisionClearance,
      pair:CollisionPairInput):Void {
    final result = TrajectoryCore.mk_report_set_collision(native,
      status,
      method,
      clearance.distance,
      clearance.required,
      clearance.timeSeconds,
      pair.segmentStart,
      pair.segmentEnd,
      clearance.resolutionNs,
      pair.objectA ?? -1,
      pair.objectB ?? -1,
      utf8(pair.nameA),
      utf8(pair.nameB));
    if (result
      != TrajectoryCoreConstants.MK_OK) {
      throw 'validationReport.setCollision failed with MotionKit error $result';
    }
    collision = ValidationCheck.fromNative(native.get_collision());
    collisionPair = CollisionPairRecord.fromNative(native.get_collision_pair());
  }

  static function utf8(text:String):std.bytes.Bytes return std.bytes.Bytes.ofString(text ?? "");

  /** Records a task-space check sampled by the planner's kinematics layer. */
  public function setTaskSpace(status:Int, worst:Float, timeSeconds:Float, tolerance:Float, resolutionNs:Int64):Void {
    final result = TrajectoryCore.mk_report_set_task_space(native, status, worst, timeSeconds, tolerance, resolutionNs);
    if (result
      != TrajectoryCoreConstants.MK_OK) {
      throw 'validationReport.setTaskSpace failed with MotionKit error $result';
    }
    checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE] =
      ValidationCheck.fromNative(native.get_checks(TrajectoryCoreConstants.MK_CHECK_TASK_SPACE));
  }

  /** A continuous whole-path upper bound, with no sampled peak timestamp.
   * The compiler must own the geometric/lowering certificate. */
  public function setTaskSpaceBound(upperBound:Float, tolerance:Float):Void {
    final result = TrajectoryCore.mk_report_set_task_space_bound(native, upperBound, tolerance);
    if (result
      != TrajectoryCoreConstants.MK_OK) {
      throw 'validationReport.setTaskSpaceBound failed with MotionKit error $result';
    }
    checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE] =
      ValidationCheck.fromNative(native.get_checks(TrajectoryCoreConstants.MK_CHECK_TASK_SPACE));
  }

  public function hasFailure():Bool {
    for (check in checks) {
      if (check.status == TrajectoryCoreConstants.MK_CHECK_FAILED) return true;
    }
    return collision.status == TrajectoryCoreConstants.MK_CHECK_FAILED;
  }

  /** Summarizes each check without treating sampled coverage as a proof. */
  public function guarantees():ValidationGuarantees {
    return ValidationGuarantees(guarantee(TrajectoryCoreConstants.MK_CHECK_POSITION),
      guarantee(TrajectoryCoreConstants.MK_CHECK_VELOCITY),
      guarantee(TrajectoryCoreConstants.MK_CHECK_ACCELERATION),
      guarantee(TrajectoryCoreConstants.MK_CHECK_JERK),
      guarantee(TrajectoryCoreConstants.MK_CHECK_CONTINUITY),
      guarantee(TrajectoryCoreConstants.MK_CHECK_TASK_SPACE),
      guaranteeOf(collision));
  }

  function guarantee(index:Int):ValidationGuarantee return guaranteeOf(checks[index]);

  static function guaranteeOf(check:ValidationCheck):ValidationGuarantee {
    if (check.status == TrajectoryCoreConstants.MK_CHECK_FAILED) return Failed;
    if (check.status != TrajectoryCoreConstants.MK_CHECK_PASSED) return Unchecked;
    return check.method == TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED ? Sampled(check.resolutionNs) : Proven;
  }
}

class ValidationCheck {
  public final value:Float;
  public final timeSeconds:Float;
  public final limit:Float;
  public final margin:Float;
  public final tolerance:Float;
  public final resolutionNs:Int64;

  public function new(public final status:Int,
      public final joint:Int,
      public final derivativeOrder:Int,
      public final method:Int,
      bounds:ValidationCheckBounds) {
    this.value = bounds.value;
    this.timeSeconds = bounds.timeSeconds;
    this.limit = bounds.limit;
    this.margin = bounds.margin;
    this.tolerance = bounds.tolerance;
    this.resolutionNs = bounds.resolutionNs;
  }

  public static function fromNative(native:mk_validation_check):ValidationCheck return ValidationCheck(native.get_status(),
    native.get_joint(),
    native.get_derivative_order(),
    native.get_method(),
    {
      value: native.get_value(),
      timeSeconds: native.get_time_seconds(),
      limit: native.get_limit(),
      margin: native.get_margin(),
      tolerance: native.get_tolerance(),
      resolutionNs: native.get_resolution_ns()
    });
}

/** The pair and segment a clearance check names; object ids are -1 when unknown. */
class CollisionPairRecord {

  public function new(public final objectA:Int, public final objectB:Int, public final segmentStart:Float,
      public final segmentEnd:Float, public final nameA:String, public final nameB:String) {}

  public static function fromNative(native:mk_collision_pair):CollisionPairRecord {
    function text(read:(Int) -> Int):String {
      final bytes = std.bytes.BytesBuffer();
      for (index in 0...TrajectoryCoreConstants.MK_ASSUMPTION_LENGTH) {
        final code = read(index);
        if (code == 0) break;
        bytes.addByte(code & 0xff);
      }
      return bytes.getBytes().toString();
    }
    final a:Int = native.get_object_a();
    final b:Int = native.get_object_b();
    return CollisionPairRecord(a,
      b,
      native.get_segment_start(),
      native.get_segment_end(),
      text(i -> native.get_name_a(i)),
      text(i -> native.get_name_b(i)));
  }
}
