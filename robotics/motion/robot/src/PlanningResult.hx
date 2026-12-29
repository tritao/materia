package materia.motion.robot;

import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationReport;

/** Output of a planning request; diagnostics belong to that request only. */
typedef PlanningResult = {
  var trajectory:Trajectory;
  var report:Null<ValidationReport>;
  var diagnostics:Array<String>;
}
