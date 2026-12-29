package materia.robot.protocol;
@:wire class ExecutionCapabilitiesMsg {
  @:id(1) public var plans:Bool;
  @:id(2) public var maximumPolynomialDegree:Int;
  @:id(3) public var maximumJoints:Int;
  @:id(4) public var maximumSegments:Int;
  @:id(5) public var timedEvents:Bool;
  @:id(6) public var replacementBoundaries:Bool;
  @:id(7) public var holdResume:Bool;
  @:id(8) public var polynomialLimits:String;
  @:id(9) public var samplingResolutionNs:Int64;
  public function new() {
    plans = false;
    maximumPolynomialDegree = 0;
    maximumJoints = 0;
    maximumSegments = 0;
    timedEvents = false;
    replacementBoundaries = false;
    holdResume = false;
    polynomialLimits = "";
    samplingResolutionNs = std.Int64.ofInt(0);
  }
}
