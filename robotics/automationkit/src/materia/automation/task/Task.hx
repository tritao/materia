package materia.automation.task;

/** Immutable identity and kind shared by declarative facility tasks. */
class Task {

  public function new(public final id:String, public final kind:TaskKind) {
    if (id == null || id == "") throw "Task requires a non-empty ID";
  }
}
