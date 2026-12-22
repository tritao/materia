package motionkit.robot;

import motionkit.robot.TimedMotionTransforms.MotionFilterSettings;
import motionkit.trajectory.ShaperImpulses;
import motionkit.trajectory.Trajectory;
import std.Int64;

/** Owned raw joint/filter history captured before publication retires it.
 * Artificial context boundaries preserve their original global clock.
 */
class TimedMotionHistory implements std.Disposable {
  final raw:Trajectory;
  final settings:MotionFilterSettings;
  final terms:Array<{leader:Int, follower:Int, ratio:Float, offset:Float}>;
  public final originNs:Int64;
  public final endNs:Int64;
  public final finalInput:Bool;
  public final drivenJoint:Null<Int>;
  var disposed = false;

  /** Takes ownership of raw on successful construction only. */
  public function new(raw:Trajectory,
      originNs:Int64,
      endNs:Int64,
      finalInput:Bool,
      settings:MotionFilterSettings,
      projection:Null<CouplingProjection>,
      drivenJoint:Null<Int>) {
    this.raw = raw;
    this.originNs = originNs;
    this.endNs = endNs;
    this.finalInput = finalInput;
    this.drivenJoint = drivenJoint;
    this.settings = copySettings(settings);
    terms = projection == null ? [] : [for (i in 0...projection.termFollowers.length) {
      leader: projection.termLeaders[i],
      follower: projection.termFollowers[i], ratio: projection.termRatios[i], offset: projection.termOffsets[i]
    }];
  }

  public function retain():TimedMotionHistory {
    live();
    var copy = copyRaw();
    try return new TimedMotionHistory(copy, originNs, endNs, finalInput, settings, projection(), drivenJoint);
    catch (error:Exception) {
      copy.dispose();
      throw error;
    }
  }

  public function copyRaw():Trajectory {
    live();
    return raw.sliceTicks(Int64.ofInt(0), raw.durationNanoseconds());
  }
  /** Copy only the bounded raw halo needed by a new publication. */
  public function copyRange(beginNs:Int64, finishNs:Int64):Trajectory {
    live();
    if (Int64.compare(beginNs, originNs) < 0 || Int64.compare(finishNs,
      endNs) > 0 || Int64.compare(beginNs, finishNs) >= 0) throw "Requested raw history range is not retained";
    return raw.sliceTicks(Int64.sub(beginNs, originNs), Int64.sub(finishNs, originNs));
  }
  public function filters():MotionFilterSettings {
    live();
    return copySettings(settings);
  }
  public function projection():Null<CouplingProjection> {
    live();
    return terms.length == 0 ? null : CouplingProjection.of(terms, raw.jointCount());
  }
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    raw.dispose();
  }
  function live():Void {
    if (disposed) throw "Retained joint/filter history has been disposed";
  }
  static function copySettings(value:MotionFilterSettings):MotionFilterSettings return {
    pressureAdvance: value.pressureAdvance,
    pressureAdvanceWindow: value.pressureAdvanceWindow,
    shapingDelay: value.shapingDelay,
    shaping: value.shaping == null ? null : [for (impulse in value.shaping) new ShaperImpulses(impulse.delays,
      impulse.amplitudes)]
  };
}
