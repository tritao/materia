package materia.robot.time;

import std.Int64;
/** Affine offset, skew, uncertainty, and validity window for a nanosecond clock mapping. */
typedef ClockMappingTiming = {
  offsetNs:Int64,
  skewPpb:Float,
  errorBoundNs:Int64,
  validFromNs:Int64,
  ?skewUncertaintyPpb:Float,
  ?validUntilNs:Int64
}

/** Explicit affine mapping between clocks whose timestamps are nanoseconds. */
class ClockMapping {
  static final MAX_EXACT_DELTA = Int64.parseString("9007199254740991");
  static final MIN_EXACT_DELTA = Int64.parseString("-9007199254740991");

  /** Target minus source time at the anchor. */
  public final offsetNs:Int64;
  /** Target clock rate relative to source, in parts per billion. */
  public final skewPpb:Float;
  public final errorBoundNs:Int64;
  /** Maximum uncertainty in skew, in parts per billion. */
  public final skewUncertaintyPpb:Float;
  /** Earliest valid timestamp in the target clock. Also the offset anchor. */
  public final validFromNs:Int64;
  /** Optional latest valid timestamp in the target clock. */
  public final validUntilNs:Null<Int64>;
  /** Provenance of this measured or configured relationship. */
  public final source:String;

  public function new(public final fromClockId:String,
      public final toClockId:String,
      timing:ClockMappingTiming,
      source:String) {
    final offsetNs = timing.offsetNs;
    final skewPpb = timing.skewPpb;
    final errorBoundNs = timing.errorBoundNs;
    final validFromNs = timing.validFromNs;
    final skewUncertaintyPpb = timing.skewUncertaintyPpb ?? 0.0;
    final validUntilNs = timing.validUntilNs;
    if (fromClockId == null || fromClockId == "" || toClockId == null || toClockId == ""
      || fromClockId == toClockId || source == null || source == "" || !Math.isFinite(skewPpb)
      || skewPpb <= -1000000000.0 || !Math.isFinite(skewUncertaintyPpb) || skewUncertaintyPpb < 0
      || Int64.compare(errorBoundNs,
      Int64.ofInt(0)) < 0 || (validUntilNs != null && Int64.compare(validUntilNs,
      validFromNs) < 0)) {
      throw "Clock mapping requires distinct clocks, provenance, positive rate, and a non-negative bound";
    }
    this.offsetNs = offsetNs;
    this.skewPpb = skewPpb;
    this.errorBoundNs = errorBoundNs;
    this.validFromNs = validFromNs;
    this.skewUncertaintyPpb = skewUncertaintyPpb;
    this.validUntilNs = validUntilNs;
    this.source = source;
  }

  /** Returns null before validity or when an exact integer-ns result cannot be represented. */
  public function map(timestampNs:Int64):Null<MappedTimestamp> {
    final sourceAnchor = checkedSubtract(validFromNs, offsetNs);
    if (sourceAnchor == null) return null;
    final delta = checkedSubtract(timestampNs, sourceAnchor);
    if (delta == null) return null;
    if (skewPpb != 0 && (Int64.compare(delta,
      MAX_EXACT_DELTA) > 0 || Int64.compare(delta, MIN_EXACT_DELTA) < 0)) {
      return null;
    }
    // The relative interval is exact as Float below 2^53 ns. Keeping the
    // absolute epoch in Int64 avoids loss of nanoseconds near today's dates.
    // fround matches Math.round's tie rule without truncating to Int32.
    final correction = skewPpb == 0 ? 0.0 : Math.fround(Int64.toFloat(delta) * skewPpb / 1000000000.0);
    if (!Math.isFinite(correction) || Math.abs(correction) > 9007199254740991.0) return null;
    final shifted = checkedAdd(timestampNs, offsetNs);
    if (shifted == null) return null;
    final value = checkedAdd(shifted, Int64.fromFloat(correction));
    if (value == null || Int64.compare(value, validFromNs) < 0 || (validUntilNs != null && Int64.compare(value,
      validUntilNs) > 0)) {
      return null;
    }
    final growth = Math.fceil(Math.abs(Int64.toFloat(delta)) * skewUncertaintyPpb / 1000000000.0);
    if (!Math.isFinite(growth) || growth > 9007199254740991.0) return null;
    final bound = checkedAdd(errorBoundNs, Int64.fromFloat(growth));
    return bound == null ? null : MappedTimestamp(value, bound);
  }

  public static function checkedAdd(left:Int64, right:Int64):Null<Int64> {
    final result = Int64.add(left, right);
    if ((Int64.compare(right, Int64.ofInt(0)) > 0 && Int64.compare(result, left) < 0) || (Int64.compare(right,
      Int64.ofInt(0)) < 0 && Int64.compare(result,
      left) > 0)) {
      return null;
    }
    return result;
  }

  public static function checkedSubtract(left:Int64, right:Int64):Null<Int64> {
    final result = Int64.sub(left, right);
    if ((Int64.compare(right, Int64.ofInt(0)) > 0 && Int64.compare(result, left) > 0) || (Int64.compare(right,
      Int64.ofInt(0)) < 0 && Int64.compare(result,
      left) < 0)) {
      return null;
    }
    return result;
  }
}
