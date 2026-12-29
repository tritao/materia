package materia.robot.core;

import materia.trajectory.validation.ValidationGuarantee;
/** Deadline enforcement and mapping to the endpoint's explicit source clock. */
class TimingCapabilities {
  public function new(public final deadlines:Bool, public final clockMapping:Bool,
      public final prediction:ValidationGuarantee) {}
}
