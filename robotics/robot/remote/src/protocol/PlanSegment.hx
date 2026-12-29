package materia.robot.protocol;

/** Polynomial coefficients are flattened joint-major for MessagePack. */
@:wire class PlanSegment {
  @:id(1) public var timeFromStartNs:Int64;
  @:id(2) public var durationNs:Int64;
  @:id(3) public var jointCount:Int;
  @:id(4) public var degree:Int;
  @:id(5) public var coefficients:Array<Float>;

  public function new(?timeFromStartNs:Int64,
      ?durationNs:Int64,
      jointCount:Int = 0,
      degree:Int = 0,
      ?coefficients:Array<Float>) {
    this.timeFromStartNs = timeFromStartNs ?? std.Int64.ofInt(0);
    this.durationNs = durationNs ?? std.Int64.ofInt(0);
    this.jointCount = jointCount;
    this.degree = degree;
    this.coefficients = coefficients ?? [];
  }
}
