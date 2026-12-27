package robotkit.streams;

import robotkit.core.SensorFrame;

/** One immutable timestamped sample, independent of control snapshot cadence. */
class SensorStreamSample {
  public final streamId:String;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;

  function new(id:String,
      public final kind:String,
      public final sequence:Int64,
      source:Int64,
      received:Int64,
      sourceClock:String,
      receivedClock:String,
      public final frame:Null<SensorFrame>,
      public final detection:Null<ImageDetectionObservation>) {
    this.streamId = id;
    sourceTimestampNs = source;
    receivedTimestampNs = received;
    sourceClockId = sourceClock;
    receivedClockId = receivedClock;
  }
  public static function sensor(value:SensorFrame):SensorStreamSample return SensorStreamSample(value.sensorId,
    value.kind,
    value.sequence,
    value.sourceTimestampNs,
    value.receivedTimestampNs,
    value.sourceClockId,
    value.receivedClockId,
    value.copy(),
    null);
  public static function inference(value:ImageDetectionObservation):SensorStreamSample return SensorStreamSample('inference/${value.pipelineId}',
    "inference",
    value.sequence,
    value.sourceTimestampNs,
    value.receivedTimestampNs,
    value.sourceClockId,
    value.receivedClockId,
    null,
    value);
  public static function smallControlFrame(value:SensorFrame):Bool return value.image == null && value.values.length
    <= 32 && value.kind != "camera" && value.kind != "lidar" && value.kind != "depth" && value.kind != "point_cloud";
}
