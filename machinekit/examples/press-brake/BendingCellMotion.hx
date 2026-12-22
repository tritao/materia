import materia.assembly.AssemblyDefinition;

/** Explicit assumed arm motion cap for the bending cell, preserved in its exported assembly. */
class BendingCellMotion {
  /** Matches the existing handling acceleration assumption, in rad/s²; not a vendor rating. */
  public static inline var ARM_ACCELERATION:Float = 2.0;

  /** Assumed metered flow for measured robot follow; the standalone press remains at its reference rate. */
  public static inline var WORKING_SPEED_MM_PER_SECOND:Float = 0.5;

  public static function configure(definition:AssemblyDefinition, prefix:String):Void {
    for (index in 0...6) {
      var id = prefix + "j" + (index + 1);
      var found = false;
      for (joint in definition.joints) if (joint.id == id) {
        if (joint.limits.acceleration != null && joint.limits.acceleration < ARM_ACCELERATION)
          throw 'Bending cell acceleration exceeds the stated drive limit for "$id"';
        joint.limits.acceleration = ARM_ACCELERATION;
        found = true;
      }
      if (!found) throw 'Bending cell lost arm joint "$id"';
    }
  }
}
