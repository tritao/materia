package materia.robot.protocol;

import std.Int64;
/** Optional field initializer for a SensorFrameMsg wire message. */
typedef SensorFrameMsgInit = {
  ?robotId:Int64,
  ?sensorId:String,
  ?kind:String,
  ?frameId:String,
  ?sequence:Int64,
  ?sourceTimestampNs:Int64,
  ?receivedTimestampNs:Int64,
  ?values:Array<Float>,
  ?linkId:String,
  ?mountPosition:Array<Float>,
  ?mountRotation:Array<Float>
}

/** Wire representation of a sensor frame; values stay transport-neutral. */
@:wire class SensorFrameMsg {
  @:id(1) public var robotId:Int64;
  @:id(2) public var sensorId:String;
  @:id(3) public var kind:String;
  @:id(4) public var frameId:String;
  @:id(5) public var sequence:Int64;
  @:id(6) public var sourceTimestampNs:Int64;
  @:id(7) public var receivedTimestampNs:Int64;
  @:id(8) public var values:Array<Float>;
  @:id(9) public var linkId:String;
  @:id(10) public var mountPosition:Array<Float>;
  @:id(11) public var mountRotation:Array<Float>;

  public function new(?init:SensorFrameMsgInit) {
    this.robotId = init?.robotId ?? Int64.ofInt(0);
    this.sensorId = init?.sensorId ?? "";
    this.kind = init?.kind ?? "";
    this.frameId = init?.frameId ?? "";
    this.sequence = init?.sequence ?? Int64.ofInt(0);
    this.sourceTimestampNs = init?.sourceTimestampNs ?? Int64.ofInt(0);
    this.receivedTimestampNs = init?.receivedTimestampNs ?? Int64.ofInt(0);
    this.values = init?.values?.copy() ?? [];
    this.linkId = init?.linkId ?? "";
    this.mountPosition = init?.mountPosition?.copy() ?? [0.0, 0.0, 0.0];
    this.mountRotation = init?.mountRotation?.copy() ?? [0.0, 0.0, 0.0, 1.0];
  }
}
