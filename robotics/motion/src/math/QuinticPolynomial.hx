package materia.motion.math;

import std.collections.ReadonlyArray;

/** Shared normalized quintics and Bernstein controls for path interpolation and geometric bounds. */
class QuinticPolynomial {
  public static function hermite(start:Array<Float>,
      end:Array<Float>,
      first:ReadonlyArray<Float>,
      last:ReadonlyArray<Float>,
      second:ReadonlyArray<Float>,
      before:ReadonlyArray<Float>,
      h:Float):Array<Array<Float>> {
    return [for (j in 0...start.length) hermiteRow(start[j], end[j], first[j], last[j], second[j], before[j], h)];
  }
  public static function hermiteRow(start:Float,
      end:Float,
      first:Float,
      last:Float,
      second:Float,
      before:Float,
      h:Float):Array<Float> {
    final a = start;
    final b = h * first;
    final c = h * h * second / 2;
    final r0 = end - a - b - c;
    final r1 = h * last - b - 2 * c;
    final r2 = h * h * before - 2 * c;
    return [a, b, c, 10 * r0 - 4 * r1 + r2 / 2, -15 * r0 + 7 * r1 - r2, 6 * r0 - 3 * r1 + r2 / 2];
  }
  public static function at(power:Array<Array<Float>>, u:Float):Array<Float> return [for (row in power) {
    var v = 0.0;
    for (k in 0...row.length) v = v * u + row[row.length - 1 - k];
    v;
  }];
  static function choose(n:Int, k:Int):Float {
    var value = 1.0;
    for (i in 0...k) value *= (n - i) / (i + 1);
    return value;
  }
  public static function bernstein(power:Array<Array<Float>>):Array<Array<Float>> return [for (row in power)
    bernsteinRow(row)];
  public static function bernsteinRow(row:Array<Float>):Array<Float> return [for (k in 0...6) {
    var v = 0.0;
    for (i in 0...k + 1) v += choose(k, i) / choose(5, i) * row[i];
    v;
  }];
  public static function split(control:Array<Array<Float>>, at:Float = 0.5):Array<Array<Array<Float>>> {
    if (!Math.isFinite(at) || at < 0 || at > 1) throw "Polynomial split outside unit interval";
    final left:Array<Array<Float>> = [];
    final right:Array<Array<Float>> = [];
    for (row in control) {
      final levels = row.copy();
      final a = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final b = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      cutInto(row, at, a, b, levels);
      left.push(a);
      right.push(b);
    }
    return [left, right];
  }
  /** Restrict Bernstein controls to an exact subinterval, still parameterized on [0,1]. */
  public static function slice(control:Array<Array<Float>>, from:Float, to:Float):Array<Array<Float>> {
    if (!Math.isFinite(from)
      || !Math.isFinite(to) || from < 0 || to > 1 || from >= to) {
      throw "Polynomial slice outside unit interval";
    }
    if (from == 0 && to == 1) return control;
    return [for (row in control) {
      final result = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final work = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      sliceRowInto(row, from, to, result, work);
      result;
    }];
  }
  /** Restrict one row with caller-owned six-element storage; work must not alias input or output. */
  public static function sliceRowInto(row:Array<Float>,
      from:Float, to:Float, result:Array<Float>, work:Array<Float>):Void {
    if (row.length != 6 || result.length != 6
      || work.length != 6 || work == row || work == result || !Math.isFinite(from) || !Math.isFinite(to)
      || from < 0 || to > 1 || from >= to) {
      throw "Invalid polynomial restriction workspace or interval";
    }
    if (to == 1) {
      for (i in 0...6) result[i] = row[i];
    }
    else {
      cutInto(row, to, result, null, work);
    }
    if (from != 0) cutInto(result, from / to, null, result, work);
  }
  static function cutInto(row:Array<Float>,
      at:Float,
      left:Null<Array<Float>>,
      right:Null<Array<Float>>,
      work:Array<Float>):Void {
    for (i in 0...6) work[i] = row[i];
    if (left != null) left[0] = work[0];
    if (right != null) right[5] = work[5];
    for (n in 1...6) {
      // Ascending updates read the unchanged right neighbour, preserving the
      // original arithmetic without allocating every de Casteljau level.
      for (i in 0...6 - n) work[i] = at == 0.5 ? (work[i] + work[i + 1]) / 2 : (1 - at) * work[i] + at * work[i + 1];
      if (left != null) left[n] = work[0];
      if (right != null) right[5 - n] = work[5 - n];
    }
  }
  /** Convexity bounds the Euclidean norm of a vector polynomial by its controls. */
  public static function differenceBound(a:Array<Array<Float>>, b:Array<Array<Float>>):Float {
    // Cache each axis row and take one square root of the largest squared
    // control norm. Summation order within each norm remains unchanged.
    var s0 = 0.0;
    var s1 = 0.0;
    var s2 = 0.0;
    var s3 = 0.0;
    var s4 = 0.0;
    var s5 = 0.0;
    var scale = 0.0;
    for (axis in 0...a.length) {
      final left = a[axis];
      final right = b[axis];
      final d0 = left[0] - right[0];
      final d1 = left[1] - right[1];
      final d2 = left[2] - right[2];
      final d3 = left[3] - right[3];
      final d4 = left[4] - right[4];
      final d5 = left[5] - right[5];
      s0 += d0 * d0;
      s1 += d1 * d1;
      s2 += d2 * d2;
      s3 += d3 * d3;
      s4 += d4 * d4;
      s5 += d5 * d5;
      scale = Math.max(scale, Math.abs(left[0]) + Math.abs(right[0]));
      scale = Math.max(scale, Math.abs(left[1]) + Math.abs(right[1]));
      scale = Math.max(scale, Math.abs(left[2]) + Math.abs(right[2]));
      scale = Math.max(scale, Math.abs(left[3]) + Math.abs(right[3]));
      scale = Math.max(scale, Math.abs(left[4]) + Math.abs(right[4]));
      scale = Math.max(scale, Math.abs(left[5]) + Math.abs(right[5]));
    }
    var squared = Math.max(Math.max(s0, s1), Math.max(s2, s3));
    squared = Math.max(squared, Math.max(s4, s5));
    return Math.sqrt(squared) + 512 * 2.220446049250313e-16 * scale;
  }
}
