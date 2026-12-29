package materia.robot.deployment;

/** Model artifact path and verified SHA-256 digest for a perception pipeline. */
typedef PerceptionModelRef = {
  path:String,
  sha256:String
}

/** Host process and consumer targets for a perception pipeline. */
typedef PerceptionRouting = {
  host:String,
  consumers:Array<String>
}

/** Detection thresholds, rate limit, thread count, and dynamic sizing for a perception pipeline. */
typedef PerceptionPipelineOptions = {
  scoreThreshold:Float,
  maxRateHz:Float,
  iouThreshold:Float,
  ?threads:Int,
  ?dynamicWidth:Int,
  ?dynamicHeight:Int
}

/** Validated deployment data. Pipeline implementation is selected in code. */
class PerceptionPipelineConfig {
  public final modelPath:String;
  public final modelSha256:String;
  public final host:String;
  public final consumers:Array<String>;
  public final scoreThreshold:Float;
  public final maxRateHz:Float;
  public final iouThreshold:Float;
  public final threads:Int;
  public final dynamicWidth:Int;
  public final dynamicHeight:Int;

  public function new(public final id:String,
      public final input:String,
      public final pipeline:String,
      model:PerceptionModelRef,
      routing:PerceptionRouting,
      options:PerceptionPipelineOptions) {
    modelPath = model.path;
    modelSha256 = model.sha256;
    host = routing.host;
    consumers = routing.consumers.copy();
    scoreThreshold = options.scoreThreshold;
    maxRateHz = options.maxRateHz;
    iouThreshold = options.iouThreshold;
    threads = options.threads ?? 1;
    dynamicWidth = options.dynamicWidth ?? 0;
    dynamicHeight = options.dynamicHeight ?? 0;
  }
}
