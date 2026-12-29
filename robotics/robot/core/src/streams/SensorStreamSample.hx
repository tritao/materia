package materia.robot.streams;

import materia.robot.core.SensorFrame;

private typedef SampleTiming = {
  var sourceTimestampNs:Int64;
  var receivedTimestampNs:Int64;
  var sourceClockId:String;
  var receivedClockId:String;
}

/** One immutable timestamped sample, independent of control snapshot cadence. */
class SensorStreamSample {
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;

  function new(public final streamId:String,
      public final kind:String,
      public final sequence:Int64,
      timing:SampleTiming,
      public final frame:Null<SensorFrame>,
      public final detection:Null<ImageDetectionObservation>) {
    sourceTimestampNs = timing.sourceTimestampNs;
    receivedTimestampNs = timing.receivedTimestampNs;
    sourceClockId = timing.sourceClockId;
    receivedClockId = timing.receivedClockId;
  }
  public static function sensor(value:SensorFrame):SensorStreamSample return SensorStreamSample(value.sensorId,
    value.kind,
    value.sequence,
    {
      sourceTimestampNs: value.sourceTimestampNs,
      receivedTimestampNs: value.receivedTimestampNs,
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId
    },
    value.copy(),
    null);
  public static function inference(value:ImageDetectionObservation):SensorStreamSample return SensorStreamSample('inference/${value.pipelineId}',
    "inference",
    value.sequence,
    {
      sourceTimestampNs: value.sourceTimestampNs,
      receivedTimestampNs: value.receivedTimestampNs,
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId
    },
    null,
    value);
  public static function smallControlFrame(value:SensorFrame):Bool return value.image == null && value.values.length
    <= 32 && value.kind != "camera" && value.kind != "lidar" && value.kind != "depth" && value.kind != "point_cloud";
}
