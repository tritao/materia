package materia.robot.streams;

import materia.robot.core.HexDigits;
import std.collections.ReadonlyArray;

/** Identity and model provenance for an image detection observation. */
typedef ImageDetectionProvenance = {
  producerId:String,
  pipelineId:String,
  sensorId:String,
  modelId:String,
  modelDigest:String,
  sourceFrameId:String
}

/** Sequence and source/receipt/completion timestamps and clocks for an image detection observation. */
typedef ImageDetectionTiming = {
  sequence:Int64,
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String,
  completedTimestampNs:Int64,
  completedClockId:String
}

/** Immutable model output with the source image's identity and distinct clocks. */
class ImageDetectionObservation {
  public final producerId:String;
  public final pipelineId:String;
  public final sensorId:String;
  public final modelId:String;
  public final modelDigest:String;
  public final sourceFrameId:String;
  public final sequence:Int64;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  public final completedTimestampNs:Int64;
  public final completedClockId:String;
  final values:Array<ImageDetection>;
  public var detections:ReadonlyArray<ImageDetection> {
    get return values;
  }

  public function new(provenance:ImageDetectionProvenance,
      timing:ImageDetectionTiming,
      detections:Array<ImageDetection>,
      public final droppedFrames:Int) {
    final producerId = provenance.producerId;
    final pipelineId = provenance.pipelineId;
    final sensorId = provenance.sensorId;
    final modelId = provenance.modelId;
    final modelDigest = provenance.modelDigest;
    final sourceFrameId = provenance.sourceFrameId;
    final sourceClockId = timing.sourceClockId;
    final receivedClockId = timing.receivedClockId;
    final completedClockId = timing.completedClockId;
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
    this.producerId = producerId;
    this.pipelineId = pipelineId;
    this.sensorId = sensorId;
    this.modelId = modelId;
    this.modelDigest = modelDigest;
    this.sourceFrameId = sourceFrameId;
    this.sequence = timing.sequence;
    this.sourceTimestampNs = timing.sourceTimestampNs;
    this.receivedTimestampNs = timing.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
    this.completedTimestampNs = timing.completedTimestampNs;
    this.completedClockId = completedClockId;
    this.values = detections.copy();
  }
}
