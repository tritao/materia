package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingImageMsg {
  @:id(1) public var width:Int;
  @:id(2) public var height:Int;
  @:id(3) public var encoding:String;
  @:id(4) public var pixels:std.bytes.Bytes;

  public function new() {
    width = 0;
    height = 0;
    encoding = "";
    pixels = std.bytes.Bytes.alloc(0);
  }
}
