package materia.robot.manipulation;

/** First load-chart failure along a sampled joint path, or a safe result. */
class PayloadCheckResult {

  public function new(public final safe:Bool,
      public final firstFailureSegment:Int,
      public final segmentFraction:Float,
      public final reason:Null<String>,
      public final checkedSamples:Int) {}
}
