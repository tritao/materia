package materia.process.manipulation;

/** The ordered patch plan; `fullyPlanned` is false if any patch could not reach 100% from any searched candidate. */
class WorkPatchPlanResult {

  public function new(public final patches:Array<WorkPatch>, public final fullyPlanned:Bool) {}
}
