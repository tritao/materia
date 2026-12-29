package materia.motion.robot;

import materia.motion.trajectory.ValidationGuarantees;

/** Position in the authored program and current path. */
class ManipulatorProgress {
  public final barrier:Null<ProgramBarrier>;
  public final guarantees:Null<ValidationGuarantees>;
  public function new(public final block:Int,
      public final op:Int, public final pathDistance:Float, ?guarantees:ValidationGuarantees, ?barrier:ProgramBarrier) {
    this.guarantees = guarantees;
    this.barrier = barrier;
  }
}
