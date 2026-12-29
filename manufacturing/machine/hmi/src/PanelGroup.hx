package materia.machine.hmi;

/** Panel parts shown together in the assembly's hierarchy: a group id and the ids of the controls in it. */
class PanelGroup {

  public function new(public final id:String, public final members:Array<String>) {}
}
