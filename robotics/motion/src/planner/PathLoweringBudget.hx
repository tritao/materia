package materia.motion.planner;

/** A caller may tighten a backend's interpolation allowance, never enlarge it. */
class PathLoweringBudget {
  public static function select(claimed:Array<Float>, requested:Null<Array<Float>>):Array<Float> {
    if (claimed == null || claimed.length == 0
      || (requested != null && requested.length != claimed.length)) {
      throw "Path lowering budget must cover every joint";
    }
    final result = requested?.copy() ?? claimed.copy();
    for (joint in 0...claimed.length) {
      if (!Math.isFinite(claimed[joint])
        || claimed[joint] <= 0 || !Math.isFinite(result[joint]) || result[joint] <= 0
        || result[joint] > claimed[joint]) {
        throw "Path lowering may only tighten its finite positive joint allowances";
      }
    }
    return result;
  }
}
