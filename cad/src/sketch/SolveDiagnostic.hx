package materia.cad.sketch;

import materia.kinematics.solve.ConstraintDiagnosis;

/** Fields used to construct a `SolveDiagnostic`. */
typedef SolveDiagnosticData = {
  status:String,
  converged:Bool,
  residual:Float,
  degreesOfFreedom:Int,
  iterations:Int,
  constraintIds:Array<String>,
  message:String,
  ?report:DiagnosisReport,
  ?degenerate:Bool,
  ?diagnosed:Bool
}

class SolveDiagnostic {
  public final status:String;
  public final converged:Bool;
  public final residual:Float;
  public final degreesOfFreedom:Int;
  public final iterations:Int;
  public final constraintIds:Array<String>;
  public final message:String;
  /** The full diagnosis (subsystems, dependency groups, suggestions); null when the sketch was invalid. */
  public final report:Null<DiagnosisReport>;
  /** The constraints are independent in general, but the solved pose loses rank (the report is the general one). */
  public final degenerate:Bool;
  /**
    False when a solve without diagnosis (a drag) reported some parts'
    previous diagnosis instead of checking them again; the next normal
    solve re-checks them.
   */
  public final diagnosed:Bool;

  public function new(data:SolveDiagnosticData) {
    this.status = data.status;
    this.converged = data.converged;
    this.residual = data.residual;
    this.degreesOfFreedom = data.degreesOfFreedom;
    this.iterations = data.iterations;
    this.constraintIds = data.constraintIds.copy();
    this.message = data.message;
    this.report = data.report;
    this.degenerate = data.degenerate ?? false;
    this.diagnosed = data.diagnosed ?? true;
  }
}
