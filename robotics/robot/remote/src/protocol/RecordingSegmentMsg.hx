package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingSegmentMsg {
  @:id(1) public var timeFromStartNs:Int64;
  @:id(2) public var durationNs:Int64;
  @:id(3) public var coefficients:Array<Array<Float>>;

  public function new() {
    timeFromStartNs = std.Int64.ofInt(0);
    durationNs = std.Int64.ofInt(0);
    coefficients = [];
  }
}
