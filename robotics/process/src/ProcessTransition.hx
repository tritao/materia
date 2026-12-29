package materia.process;

/** Logged process state and path distance at the transition. */
class ProcessTransition {

  public function new(public final state:ProcessRunState, public final distance:Float, public final reason:String) {}
}
