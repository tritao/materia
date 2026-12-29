package materia.robot.core;

/** Transport-independent fault reported by a logical robot. */
class RobotFault {

  public function new(public final id:RobotId, public final code:Int, public final message:String,
      public final fatal:Bool) {}
}
