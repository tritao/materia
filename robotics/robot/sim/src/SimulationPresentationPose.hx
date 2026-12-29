package materia.robot.simulation;

/** One immutable body pose copied from a shared simulation presentation. */
struct SimulationPresentationPose {
  public final kind:Int;
  public final robotIndex:Int;
  public final linkIndex:Int;
  public final position:Array<Float>;
  public final rotation:Array<Float>;
}
