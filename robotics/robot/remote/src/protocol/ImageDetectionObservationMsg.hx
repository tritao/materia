package materia.robot.protocol;

import materia.robot.streams.ImageDetectionObservation;
import std.Int64;

/** Optional field initializer for an ImageDetectionObservationMsg wire message. */
typedef ImageDetectionObservationMsgInit = {
  ?robotId:Int64,
  ?ordinal:Int64,
  ?producerId:String,
  ?pipelineId:String,
  ?sensorId:String,
  ?modelId:String,
  ?modelDigest:String,
  ?sourceFrameId:String,
  ?sequence:Int64,
  ?sourceTimestampNs:Int64,
  ?receivedTimestampNs:Int64,
  ?sourceClockId:String,
  ?receivedClockId:String,
  ?completedTimestampNs:Int64,
  ?completedClockId:String,
  ?detections:Array<ImageDetectionMsg>,
  ?droppedFrames:Int
}

@:wire class ImageDetectionObservationMsg {
  @:id(1) public var robotId:Int64;
  @:id(2) public var ordinal:Int64;
  @:id(3) public var producerId:String;
  @:id(4) public var pipelineId:String;
  @:id(5) public var sensorId:String;
  @:id(6) public var modelId:String;
  @:id(7) public var modelDigest:String;
  @:id(8) public var sourceFrameId:String;
  @:id(9) public var sequence:Int64;
  @:id(10) public var sourceTimestampNs:Int64;
  @:id(11) public var receivedTimestampNs:Int64;
  @:id(12) public var sourceClockId:String;
  @:id(13) public var receivedClockId:String;
  @:id(14) public var completedTimestampNs:Int64;
  @:id(15) public var completedClockId:String;
  @:id(16) public var detections:Array<ImageDetectionMsg>;
  @:id(17) public var droppedFrames:Int;
  @:id(18) public var logicalRobotId:String;

  public function new(?init:ImageDetectionObservationMsgInit) {
    this.robotId = init?.robotId ?? Int64.ofInt(0);
    this.ordinal = init?.ordinal ?? Int64.ofInt(0);
    this.producerId = init?.producerId ?? "";
    this.pipelineId = init?.pipelineId ?? "";
    this.sensorId = init?.sensorId ?? "";
    this.modelId = init?.modelId ?? "";
    this.modelDigest = init?.modelDigest ?? "";
    this.sourceFrameId = init?.sourceFrameId ?? "";
    this.sequence = init?.sequence ?? Int64.ofInt(0);
    this.sourceTimestampNs = init?.sourceTimestampNs ?? Int64.ofInt(0);
    this.receivedTimestampNs = init?.receivedTimestampNs ?? Int64.ofInt(0);
    this.sourceClockId = init?.sourceClockId ?? "";
    this.receivedClockId = init?.receivedClockId ?? "";
    this.completedTimestampNs = init?.completedTimestampNs ?? Int64.ofInt(0);
    this.completedClockId = init?.completedClockId ?? "";
    this.detections = init?.detections?.copy() ?? [];
    this.droppedFrames = init?.droppedFrames ?? 0;
    this.logicalRobotId = "";
  }

  public static function fromObservation(robotId:Int64, ordinal:Int64,
      value:ImageDetectionObservation):ImageDetectionObservationMsg return ImageDetectionObservationMsg({
        robotId: robotId,
        ordinal: ordinal,
        producerId: value.producerId,
        pipelineId: value.pipelineId,
        sensorId: value.sensorId,
        modelId: value.modelId,
        modelDigest: value.modelDigest,
        sourceFrameId: value.sourceFrameId,
        sequence: value.sequence,
        sourceTimestampNs: value.sourceTimestampNs,
        receivedTimestampNs: value.receivedTimestampNs,
        sourceClockId: value.sourceClockId,
        receivedClockId: value.receivedClockId,
        completedTimestampNs: value.completedTimestampNs,
        completedClockId: value.completedClockId,
        detections: [for (detection in value.detections) ImageDetectionMsg.fromDetection(detection)],
        droppedFrames: value.droppedFrames
      });

  public function toObservation():ImageDetectionObservation return ImageDetectionObservation({
    producerId: producerId,
    pipelineId: pipelineId,
    sensorId: sensorId,
    modelId: modelId,
    modelDigest: modelDigest,
    sourceFrameId: sourceFrameId
  },
    {
      sequence: sequence,
      sourceTimestampNs: sourceTimestampNs,
      receivedTimestampNs: receivedTimestampNs,
      sourceClockId: sourceClockId,
      receivedClockId: receivedClockId,
      completedTimestampNs: completedTimestampNs,
      completedClockId: completedClockId
    },
    [for (detection in detections) detection.toDetection()],
    droppedFrames);
}
