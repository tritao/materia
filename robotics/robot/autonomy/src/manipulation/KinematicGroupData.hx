package materia.robot.manipulation;

import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.SwivelTask;

/**
 * What evaluating a `KinematicGroup` writes: the model state, its snapshot and the solvers'
 * scratch. The group stays unchanged, so one group serves any number of threads, each evaluating
 * in data of its own (`KinematicGroup.threadLocalData`, or `newData` for a caller that keeps it).
 */
class KinematicGroupData {
  public final state:KinematicState;
  public final snapshot:KinematicSnapshot;
  public final workspace:SolverWorkspace;
  /** Numeric pose queries evaluated in this caller-owned or thread-local context. */
  public var numericSolves:Int = 0;
  /** Measures the swivel of a redundant arm (it keeps scratch of its own); null without one. */
  public final swivelProbe:Null<SwivelTask>;

  /** Made by `KinematicGroup.newData`, which knows the group's swivel. */
  public function new(public final group:KinematicGroup, swivelProbe:Null<SwivelTask>) {
    this.swivelProbe = swivelProbe;
    state = KinematicState(group.model);
    snapshot = KinematicSnapshot(group.model);
    workspace = SolverWorkspace();
  }
}
