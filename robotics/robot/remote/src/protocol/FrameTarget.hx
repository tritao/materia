package materia.robot.protocol;

@:wire class FrameTarget {
  @:id(1) public var robotId:Int64;
  @:id(2) public var frame:String;
  @:id(3) public var position:Array<Float>;
  @:id(4) public var rotation:Array<Float>;
  @:id(5) public var expiryNs:Int64;

  public function new(?robotId:Int64 = null,
      frame:String = "",
      ?position:Array<Float> = null,
      ?rotation:Array<Float> = null,
      ?expiryNs:Int64 = null) {
    this.robotId = robotId ?? std.Int64.ofInt(0);
    this.frame = frame;
    this.position = position ?? [];
    this.rotation = rotation ?? [];
    this.expiryNs = expiryNs ?? std.Int64.ofInt(0);
  }
}
