package materia.motion.axis;

/** Optional home coordinate and explicit per-joint scale/offset mapping for `MotionAxisBlueprint`. */
typedef MotionAxisOptions = {
  ?homePosition:Float,
  ?jointScales:Array<Float>,
  ?jointOffsets:Array<Float>
}

/**
 * Stable logical-axis mapping authored separately from runtime joint indices.
 * Multiple joint IDs are supported so dual-motor axes do not need a different
 * public MotionSystem API later.
 */
class MotionAxisBlueprint {
  public final jointIds:Array<String>;
  public final homePosition:Float;
  public final jointScales:Array<Float>;
  public final jointOffsets:Array<Float>;
  /** Explicit task-to-joint maps override model transmissions; deprecated. */
  public final hasExplicitMapping:Bool;

  public function new(public final id:String,
      jointIds:Array<String>,
      public final lowerLimit:Float,
      public final upperLimit:Float,
      public final maxVelocity:Float = 0.0,
      public final maxAcceleration:Float = 0.0,
      ?options:MotionAxisOptions) {
    final homePosition = options?.homePosition;
    final jointScales = options?.jointScales;
    final jointOffsets = options?.jointOffsets;
    if (id == null || id.trim() == "") throw "Motion axis needs a non-empty ID";
    if (jointIds == null || jointIds.length == 0) throw 'Motion axis "$id" needs at least one joint';
    if (!Math.isFinite(lowerLimit)
      || !Math.isFinite(upperLimit) || lowerLimit > upperLimit) {
      throw 'Motion axis "$id" has invalid logical limits';
    }
    requireNonnegative(maxVelocity, "maximum velocity", id);
    requireNonnegative(maxAcceleration, "maximum acceleration", id);
    final scales = jointScales?.copy() ?? [for (_ in jointIds) 1.0];
    final offsets = jointOffsets?.copy() ?? [for (_ in jointIds) 0.0];
    if (scales.length != jointIds.length
      || offsets.length != jointIds.length) {
      throw 'Motion axis "$id" joint mapping lengths do not match';
    }
    for (scale in scales) {
      if (!Math.isFinite(scale)
        || scale == 0.0) {
        throw 'Motion axis "$id" has an invalid joint scale';
      }
    }
    for (offset in offsets) {
      if (!Math.isFinite(offset)) throw 'Motion axis "$id" has an invalid joint offset';
    }
    final chosenHome = homePosition ?? lowerLimit;
    if (!Math.isFinite(chosenHome) || chosenHome < lowerLimit
      || chosenHome > upperLimit) {
      throw 'Motion axis "$id" home position is outside its limits';
    }
    this.jointIds = jointIds.copy();
    this.homePosition = chosenHome;
    this.jointScales = scales;
    this.jointOffsets = offsets;
    this.hasExplicitMapping = jointScales != null || jointOffsets != null;
  }

  static function requireNonnegative(value:Float, label:String, id:String):Void {
    if (!Math.isFinite(value) || value < 0.0) throw 'Motion axis "$id" $label must be finite and non-negative';
  }
}
