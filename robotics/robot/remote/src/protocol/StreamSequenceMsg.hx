package materia.robot.protocol;
@:wire class StreamSequenceMsg {
  @:id(1) public var streamId:String;
  @:id(2) public var kind:String;
  @:id(3) public var sequence:Int64;
  @:id(4) public var sourceClockId:String;
  public function new(streamId:String = "",
      kind:String = "",
      ?sequence:Int64,
      sourceClockId:String = "unspecified") {
    this.streamId = streamId;
    this.kind = kind;
    this.sequence = sequence ?? std.Int64.ofInt(0);
    this.sourceClockId = sourceClockId;
  }
  public function value():materia.robot.streams.StreamSequence return materia.robot.streams.StreamSequence(streamId,
    kind,
    sequence,
    sourceClockId);
  public static function values(source:Array<StreamSequenceMsg>):Array<materia.robot.streams.StreamSequence> return [for (value in source)
    value.value()];
}
