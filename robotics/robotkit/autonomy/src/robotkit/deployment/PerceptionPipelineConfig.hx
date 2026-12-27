package robotkit.deployment;

/** Validated deployment data. Pipeline implementation is selected in code. */
class PerceptionPipelineConfig {
  public final consumers:Array<String>;

  public function new(public final id:String,
      public final input:String,
      public final pipeline:String,
      public final modelPath:String,
      public final modelSha256:String,
      public final host:String,
      consumers:Array<String>,
      public final scoreThreshold:Float,
      public final maxRateHz:Float,
      public final iouThreshold:Float,
      public final threads:Int = 1,
      public final dynamicWidth:Int = 0,
      public final dynamicHeight:Int = 0) {
    this.consumers = consumers.copy();
  }
}
