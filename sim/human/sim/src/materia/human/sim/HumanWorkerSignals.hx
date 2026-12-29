package materia.human.sim;

/** Safety sample from one completed simulation tick. Distances are metres. */
class HumanWorkerSignals {

  public function new(public final time:Float, public final zones:Array<String>,
      public final separation:Map<String, Float>) {}
}
