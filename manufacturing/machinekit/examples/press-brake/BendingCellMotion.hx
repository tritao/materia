import materia.assembly.AssemblyDefinition;

/** Explicit assumed arm motion cap for the bending cell, preserved in its exported assembly. */
class BendingCellMotion {
  /** Matches the existing handling acceleration assumption, in rad/s²; not a vendor rating. */
  public static inline final ARM_ACCELERATION:Float = 2.0;

  /** Assumed metered flow for measured robot follow; the standalone press remains at its reference rate. */
  public static inline final WORKING_SPEED_MM_PER_SECOND:Float = 0.5;

  public static function configure(definition:AssemblyDefinition, prefix:String):Void {
    for (index in 0...6) {
      final id = prefix + "j" + (index + 1);
      var found = false;
      for (jIndex in 0...definition.joints.length) {
        final joint = definition.joints[jIndex];
        if (joint.id == id) {
          final l = joint.limits;
          if (l.acceleration != null && l.acceleration < ARM_ACCELERATION)
            throw 'Bending cell acceleration exceeds the stated drive limit for "$id"';
          definition.joints[jIndex] = {
            id: joint.id,
            type: joint.type,
            role: joint.role,
            parent: joint.parent,
            parentConnector: joint.parentConnector,
            child: joint.child,
            childConnector: joint.childConnector,
            axis: joint.axis,
            limits: {
              lower: l.lower,
              upper: l.upper,
              velocity: l.velocity,
              effort: l.effort,
              overtravel: l.overtravel,
              acceleration: ARM_ACCELERATION,
              jerk: l.jerk,
              rackingTolerance: l.rackingTolerance,
              assumptions: l.assumptions,
              detents: l.detents,
              rest: l.rest
            },
            defaultValue: joint.defaultValue,
            closureTolerance: joint.closureTolerance,
            driven: joint.driven,
            includePath: joint.includePath,
            passive: joint.passive,
            stop: joint.stop,
            biasForce: joint.biasForce
          };
          found = true;
        }
      }
      if (!found) throw 'Bending cell lost arm joint "$id"';
    }
  }
}
