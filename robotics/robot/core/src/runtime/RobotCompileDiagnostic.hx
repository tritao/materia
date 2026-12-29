package materia.robot.runtime;

/** One actionable semantic error found while compiling a RobotModel. */
class RobotCompileDiagnostic {

  public function new(public final code:String, public final path:String, public final message:String) {}

  public function toString():String return '$code at $path: $message';
}
