package materia.robot.protocol;

/** Optional field initializer for a CameraFrame wire message. */
typedef CameraFrameInit = {
  ?robotId:Int64,
  ?sensorId:String,
  ?kind:String,
  ?frameId:String,
  ?sequence:Int64,
  ?sourceTimestampNs:Int64,
  ?receivedTimestampNs:Int64,
  ?width:Int,
  ?height:Int,
  ?format:PixelFormat,
  ?pixels:BufferRef,
  ?linkId:String,
  ?mountPosition:Array<Float>,
  ?mountRotation:Array<Float>,
  ?sourceClockId:String,
  ?receivedClockId:String
}

@:wire class CameraFrame {
  @:id(1) public var robotId:Int64;
  @:id(2) public var sensorId:String;
  @:id(3) public var kind:String;
  @:id(4) public var frameId:String;
  @:id(5) public var sequence:Int64;
  @:id(6) public var sourceTimestampNs:Int64;
  @:id(7) public var receivedTimestampNs:Int64;
  @:id(8) public var width:Int;
  @:id(9) public var height:Int;
  @:id(10) public var format:PixelFormat;
  @:id(11) public var pixels:BufferRef;
  @:id(12) public var linkId:String;
  @:id(13) public var mountPosition:Array<Float>;
  @:id(14) public var mountRotation:Array<Float>;
  @:id(15) public var sourceClockId:String;
  @:id(16) public var receivedClockId:String;

  public function new(?init:CameraFrameInit) {
    this.robotId = init?.robotId ?? std.Int64.ofInt(0);
    this.sensorId = init?.sensorId ?? "";
    this.kind = init?.kind ?? "camera";
    this.frameId = init?.frameId ?? "";
    this.sequence = init?.sequence ?? std.Int64.ofInt(0);
    this.sourceTimestampNs = init?.sourceTimestampNs ?? std.Int64.ofInt(0);
    this.receivedTimestampNs = init?.receivedTimestampNs ?? std.Int64.ofInt(0);
    this.width = init?.width ?? 0;
    this.height = init?.height ?? 0;
    this.format = init?.format ?? PixelFormat.RGB8;
    this.pixels = init?.pixels ?? BufferRef();
    this.linkId = init?.linkId ?? "";
    this.mountPosition = init?.mountPosition?.copy() ?? [0.0, 0.0, 0.0];
    this.mountRotation = init?.mountRotation?.copy() ?? [0.0, 0.0, 0.0, 1.0];
    this.sourceClockId = init?.sourceClockId ?? "unspecified";
    this.receivedClockId = init?.receivedClockId ?? "robotkit.monotonic";
  }
}
