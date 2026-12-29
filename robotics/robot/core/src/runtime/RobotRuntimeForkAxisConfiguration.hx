package materia.robot.runtime;

/** A fork role resolved to a runtime joint slot and authored joint limits. */
class RobotRuntimeForkAxisConfiguration {

  public function new(public final jointIndex:Int, public final jointName:String, public final minimum:Float,
      public final maximum:Float) {}
}
