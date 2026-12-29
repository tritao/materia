package materia.machine.assembly;

/** Rules inspect the same candidate without modifying it. Subjects are member or
    joint IDs, or the empty string for a finding about the entire assembly. */
typedef AssemblyRule = (MachineAssembly) -> Diagnostics;

/** A fixed set of checks for one host. No process-wide registration. */
class AssemblyValidation {
  final rules:Array<AssemblyRule>;

  public function new(?additional:Array<AssemblyRule>) {
    rules = [MotorMountChecks.check];
    if (additional != null) {
      for (rule in additional) rules.push(rule);
    }
  }

  public function check(assembly:MachineAssembly):Diagnostics {
    final result = Diagnostics();
    // Engineering rules rely on a solvable graph.
    try assembly.solvedPoses() catch (error:Exception) {
      result.error("assembly.solve", "", error.message);
      return result;
    }
    for (rule in rules) {
      try {
        final findings = rule(assembly);
        for (item in findings.items) result.add(item.severity, item.code, item.subject, item.message);
      } catch (error:Exception) {
        result.error("assembly.rule", "", error.message);
      }
    }
    return result;
  }
}
