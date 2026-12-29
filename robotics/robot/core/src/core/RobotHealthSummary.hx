package materia.robot.core;

/** Aggregate health counts; it contains no adapter references. */
class RobotHealthSummary {

  public function new(public final total:Int, public final ready:Int, public final connecting:Int,
      public final disconnected:Int, public final faulted:Int) {}
}
