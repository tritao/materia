package materia.robot.perception;

import materia.robot.streams.ImageDetectionObservation;

import materia.robot.core.SensorFrame;

/** Routes camera frames to configured pipelines; submit does not wait for inference. */
class PerceptionHost implements std.Disposable {
  final pipelines:Array<PerceptionPipeline>;
  public function new(pipelines:Array<PerceptionPipeline>) {
    if (pipelines == null) throw "PerceptionHost needs pipelines";
    this.pipelines = pipelines.copy();
    final ids = Map<String, Bool>();
    for (pipeline in this.pipelines) {
      if (pipeline == null || pipeline.id() == null
        || pipeline.id() == "" || ids.exists(pipeline.id())) {
        throw "PerceptionHost needs distinct pipeline IDs";
      }
      ids.set(pipeline.id(), true);
    }
  }
  public function submit(frame:SensorFrame):Void {
    if (frame == null) throw "PerceptionHost needs a sensor frame";
    for (pipeline in pipelines) {
      if (pipeline.sensorId() == frame.sensorId) pipeline.submit(frame);
    }
  }
  public function poll():Array<ImageDetectionObservation> {
    final output:Array<ImageDetectionObservation> = [];
    for (pipeline in pipelines) {
      try {
        for (value in pipeline.poll()) output.push(value);
      } catch (error:Exception) {
        println('perception pipeline ${pipeline.id()} poll failed: $error');
      }
    }
    return output;
  }
  public function dispose():Void for (pipeline in pipelines) pipeline.dispose();
}
