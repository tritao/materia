package materia.motion.robot;

import runtime.FloatBits;
import std.Int64;
import std.collections.ReadonlyArray;

/** Flat geometry proof: per-joint reserved allowance and the accumulated
 * uniform error of materialized restarts. No preceding trajectory is retained.
 */
class RetimingErrorBudget {
  public static inline final NATIVE_SHARE = 0.5;
  final limits:Array<Float>;
  public function new(limits:ReadonlyArray<Float>, public final spent:Float = 0.0) {
    if (limits == null || limits.length == 0
      || !Math.isFinite(spent) || spent < 0) {
      throw "Retiming needs finite reserved geometry allowances";
    }
    this.limits = limits.copy();
    for (limit in limits) {
      if (!Math.isFinite(limit)
        || limit <= 0 || spent > limit) {
        throw "Retiming exceeds its reserved joint geometry allowance";
      }
    }
  }
  public static function nativeAllowance(original:Float):Float {
    if (!Math.isFinite(original) || original <= 0) throw "Lowering needs a finite positive allowance";
    var half = original * NATIVE_SHARE;
    // Division by two is exact except at the subnormal boundary. Round the
    // native share down there so the two allocations cannot exceed the claim.
    if (half * 2 > original) half = FloatBits.fromInt64(Int64.sub(FloatBits.toInt64(half), Int64.ofInt(1)));
    if (half <= 0) throw "Lowering allowance cannot represent a separate restart reserve";
    return half;
  }
  /** The other half is passed to native lowering before source publication. */
  public static function reserve(original:Array<Float>):RetimingErrorBudget return RetimingErrorBudget([for (value in original)
    value - nativeAllowance(value)]);
  public function jointCount():Int return limits.length;
  public function allowances():ReadonlyArray<Float> return limits;
  public static function combine(values:Array<RetimingErrorBudget>):RetimingErrorBudget {
    if (values == null
      || values.length == 0 || values[0] == null) {
      throw "Retiming needs every source's geometry reserve";
    }
    final limits = values[0].allowances().copy();
    var spent = 0.0;
    for (value in values) {
      if (value == null
        || value.jointCount() != limits.length) {
        throw "Retiming sources have different geometry budgets";
      }
      final next = value.allowances();
      for (joint in 0...limits.length) limits[joint] = Math.min(limits[joint], next[joint]);
      spent = Math.max(spent, value.spent);
    }
    return RetimingErrorBudget(limits, spent);
  }
  public function nextTolerance(preferred:Float):Float {
    if (!Math.isFinite(preferred) || preferred <= 0) throw "Retiming needs a positive requested accuracy";
    var remaining = Math.POSITIVE_INFINITY;
    for (limit in limits) remaining = Math.min(remaining, limit - spent);
    // Retain headroom for further restarts and outward-rounded accumulation.
    final tolerance = Math.min(preferred, remaining / 2);
    if (!Math.isFinite(tolerance) || tolerance <= 0
      || spent + tolerance <= spent) {
      throw "Held restart has exhausted its representable geometry reserve";
    }
    return tolerance;
  }
  public function spend(tolerance:Float):RetimingErrorBudget {
    if (!Math.isFinite(tolerance)
      || tolerance <= 0 || spent + tolerance <= spent) {
      throw "Retiming error accumulation is not representable";
    }
    // One binary64 successor encloses addition rounding, including subnormals;
    // never recover budget by concatenating fresh successor windows.
    final total = FloatBits.fromInt64(Int64.add(FloatBits.toInt64(spent + tolerance), Int64.ofInt(1)));
    return RetimingErrorBudget(limits, total);
  }
}
