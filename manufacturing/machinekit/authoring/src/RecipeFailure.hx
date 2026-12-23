package machinekit.authoring;

import componentkit.ComponentDiagnostic;

/** Carry a source identity across throwing MachineKit constructors and graph operations. */
internal class RecipeFailure extends Exception {
  public final issue:ComponentDiagnostic;

  public function new(code:String, id:String, message:String) {
    super(message);
    issue = new ComponentDiagnostic(code, id, message);
  }
}
