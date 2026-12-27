package machinekit.authoring;

import componentkit.ComponentDiagnostic;

/**
  Carry a source identity across throwing MachineKit constructors and graph operations.
  A code starting `directed.` is an unresolved directed dependency (a cycle, a second writer of a coordinate, a missing
  face). No numerical solve was involved: that diagnosis is `AssemblyMateSolveResult`, for geometric mates only.
 */
internal class RecipeFailure extends Exception {
  public final issue:ComponentDiagnostic;

  public function new(code:String, id:String, message:String) {
    super(message);
    issue = new ComponentDiagnostic(code, id, message);
  }
}
