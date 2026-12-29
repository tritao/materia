package materia.robot.simulation;

/** Closed assembly edge between two links in an existing tree. */
class SimulationClosure {
  public final anchorParent:Array<Float>;
  public final axisParent:Array<Float>;

  public function new(public final parentLink:Int, public final childLink:Int, public final type:Int,
      anchorParent:Array<Float>, axisParent:Array<Float>) {
    this.anchorParent = anchorParent.copy();
    this.axisParent = axisParent.copy();
  }
}
