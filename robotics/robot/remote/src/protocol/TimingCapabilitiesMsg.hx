package materia.robot.protocol;
@:wire class TimingCapabilitiesMsg {
  @:id(1) public var deadlines:Bool;
  @:id(2) public var clockMapping:Bool;
  @:id(3) public var prediction:String;
  @:id(4) public var samplingResolutionNs:Int64;
  public function new() {
    deadlines = false;
    clockMapping = false;
    prediction = "";
    samplingResolutionNs = std.Int64.ofInt(0);
  }
}
