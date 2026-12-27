package processkit;

/** A contiguous part of an authored run, with its checked final joint posture. */
class CheckedWeldRun {
  public final from:Int;
  public final to:Int;
  public final endJoints:Array<Float>;

  public function new(from:Int, to:Int, endJoints:Array<Float>) {
    this.from = from;
    this.to = to;
    this.endJoints = endJoints.copy();
  }
}

/** Keep continuous deposition where it is feasible, otherwise prove a complete
 * partition with the fewest ignitions. The checker owns geometry, timing,
 * process passes and clearance; a rejected join does not reject its seams. */
class WeldRunPlanner {
  public static function partition(segments:Int, start:Array<Float>,
      check:(Int, Int, Array<Float>) -> Array<Float>):Array<CheckedWeldRun> {
    if (segments < 1 || start == null || start.length == 0 || check == null)
      throw "Weld run partition requires segments, an initial posture and a checker";
    for (value in start) {
      if (!Math.isFinite(value)) throw "Invalid weld run initial posture";
    }
    return new WeldRunSearch(segments, start.length, check).solve(start);
  }
}

private class WeldRunSearch {
  final segments:Int;
  final joints:Int;
  final check:(Int, Int, Array<Float>) -> Array<Float>;
  final reasons:Array<String> = [];

  public function new(segments:Int, joints:Int, check:(Int, Int, Array<Float>) -> Array<Float>) {
    this.segments = segments;
    this.joints = joints;
    this.check = check;
  }

  public function solve(start:Array<Float>):Array<CheckedWeldRun> {
    for (count in 1...segments + 1) {
      var found = search(0, start, count);
      if (found != null) return found;
    }
    throw 'No checked partition covers the complete weld run: ${reasons.join("; ")}';
  }

  function search(from:Int, start:Array<Float>, remaining:Int):Null<Array<CheckedWeldRun>> {
    var longest = segments - remaining + 1;
    // At a fixed ignition count, prefer the longest first continuous portion.
    for (shorter in 0...(remaining == 1 ? 1 : longest - from)) {
      var to = longest - shorter;
      var end:Array<Float>;
      try {
        end = check(from, to, start.copy());
        if (end == null || end.length != joints) throw "Checker returned an incompatible joint posture";
        for (value in end) {
          if (!Math.isFinite(value)) throw "Checker returned a nonfinite joint posture";
        }
        end = end.copy();
      } catch (error:Exception) {
        if (reasons.length < 8) reasons.push('segments $from..$to: ${error}');
        continue;
      }
      var part = new CheckedWeldRun(from, to, end);
      if (remaining == 1) return [part];
      var tail = search(to, end, remaining - 1);
      if (tail != null) return [part].concat(tail);
    }
    return null;
  }
}
