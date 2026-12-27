package robotkit.streams;

import robotkit.core.HexDigits;
import std.collections.ReadonlyArray;

/** Immutable model output with the source image's identity and distinct clocks. */
class ImageDetectionObservation {
  final values:Array<ImageDetection>;
  public var detections:ReadonlyArray<ImageDetection> {
    get return values;
  }

  public function new(public final producerId:String,
      public final pipelineId:String,
      public final sensorId:String,
      public final modelId:String,
      public final modelDigest:String,
      public final sourceFrameId:String,
      public final sequence:Int64,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String,
      public final completedTimestampNs:Int64,
      public final completedClockId:String,
      detections:Array<ImageDetection>,
      public final droppedFrames:Int) {
    if (producerId == null || producerId == ""
      || pipelineId == null || pipelineId == "" || sensorId == null || sensorId == "" || modelId == null
      || modelId == "" || modelDigest == null
      || !HexDigits.isLower(modelDigest, 64) || sourceFrameId == null
      || sourceFrameId == "" || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "" || completedClockId == null || completedClockId == "" || detections == null
      || droppedFrames < 0) {
      throw "ImageDetectionObservation requires provenance, clocks, and detections";
    }
    for (value in detections) {
      if (value == null) throw "Null image detection";
    }
    this.values = detections.copy();
  }
}
