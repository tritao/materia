package materia.robot.execution;

/** One runtime output change, including synthetic safety transitions. */
class FiredProcessEvent {

  public function new(public final planId:Int64,
      public final channel:String,
      public final value:ProcessEventValue,
      public final scheduledTimeNs:Int64,
      public final appliedOwnerTimeNs:Int64,
      public final cause:Int) {}
}
