package motionkit.planner;

import std.Int64;
import MotionKitNative;
import TrajectoryCore;
import motionkit.path.PathTimeLaw;
import motionkit.path.PathTimeLaw.PathTimeStage;
import motionkit.trajectory.ShaperImpulses;

struct PathSourceBlock {
  public final beginDistance:Float;
  public final endDistance:Float;
  public final maxVelocity:Float;
  public final maxAcceleration:Float;
  public final maxJerk:Float;
  public final generatingVelocity:Float;
  public final generatingAcceleration:Float;
  public final generatingJerk:Float;
}

/** Independently owned affine preparation and delayed raw distance history.
 * Safe rectangular bounds and finite-profile generating controls are distinct:
 * a previously certified finite profile may use controls outside those boxes.
 * These values supply provenance for replanning, not an execution certificate.
 */
@:allow(motionkit.path.PathTimeLaw) class PathTimingSource implements std.Disposable {
  final law:PathTimeLaw;
  var disposed = false;
  public final outputEpochNs:Int64;
  public final rawBeginNs:Int64;
  public final rawEndNs:Int64;
  public final rawStageCount:Int;
  public final blockCount:Int;
  public final impulseCount:Int;

  function new(law:PathTimeLaw, info:mk_path_source_info) {
    this.law = law;
    outputEpochNs = info.get_output_epoch_ns();
    rawBeginNs = info.get_raw_begin_ns();
    rawEndNs = info.get_raw_end_ns();
    rawStageCount = info.get_raw_stage_count();
    blockCount = info.get_block_count();
    impulseCount = info.get_impulse_count();
  }

  public function retain():PathTimingSource {
    live();
    var result = law.retainSource();
    if (result == null) throw "Retained affine source lost its immutable preparation";
    return result;
  }

  /** Stages retain the true global source clock, including the delayed halo. */
  public function rawStages(maxStages:Int):Array<PathTimeStage> {
    live();
    if (maxStages <= 0 || rawStageCount > maxStages) throw "Retained raw source exceeds its explicit stage budget";
    return [for (index in 0...rawStageCount) {
      var result = MotionKitNative.mk_time_law_source_stage(law.borrow(), index);
      check(result.status, "stage");
      var s = result.out_stage;
      new PathTimeStage(s.get_start_ns(),
        s.get_duration_ns(),
        s.get_start_s(),
        s.get_speed(),
        s.get_acceleration(),
        s.get_jerk(),
        s.get_snap(),
        s.get_crackle());
    }];
  }

  public function block(index:Int):PathSourceBlock {
    live();
    if (index < 0 || index >= blockCount) throw "Retained affine block index is outside the source";
    var result = MotionKitNative.mk_time_law_source_block(law.borrow(), index);
    check(result.status, "block");
    var b = result.out_block;
    return new PathSourceBlock(beginDistance: b.get_begin_s(),
      endDistance: b.get_end_s(),
      maxVelocity: b.get_max_velocity(),
      maxAcceleration: b.get_max_acceleration(),
      maxJerk: b.get_max_jerk(),
      generatingVelocity: b.get_generating_velocity(),
      generatingAcceleration: b.get_generating_acceleration(),
      generatingJerk: b.get_generating_jerk());
  }

  /** Right-hand block owns a shared distance boundary; final endpoint is closed. */
  public function blockAt(distance:Float):PathSourceBlock {
    live();
    if (!Math.isFinite(distance)) throw "Retained source needs a finite path distance";
    var low = 0, high = blockCount;
    while (low < high) {
      var middle = (low + high) >> 1;
      if (block(middle).beginDistance <= distance) low = middle + 1;
      else high = middle;
    }
    if (low == 0) throw "Requested distance precedes the retained path";
    var result = block(low - 1);
    if (distance > result.endDistance) throw "Requested distance exceeds the retained path";
    return result;
  }

  public function impulses():Null<ShaperImpulses> {
    live();
    if (impulseCount == 0) return null;
    var delays:Array<Float> = [], weights:Array<Float> = [];
    for (index in 0...impulseCount) {
      var result = MotionKitNative.mk_time_law_source_impulse(law.borrow(), index);
      check(result.status, "impulse");
      var impulse = result.out_impulse;
      delays.push(Int64.toFloat(impulse.get_delay_ns()) * 1e-9);
      weights.push(impulse.get_amplitude());
    }
    return new ShaperImpulses(delays, weights);
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    law.dispose();
  }
  function live():Void {
    if (disposed) throw "Retained path source has been disposed";
  }
  static function check(status:Int, part:String):Void {
    if (status != TrajectoryCoreConstants.MK_OK) throw 'path.source.$part failed with MotionKit error $status';
  }
}
