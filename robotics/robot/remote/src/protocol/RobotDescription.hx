package materia.robot.protocol;

@:wire class RobotDescription {
  @:id(1) public var robotId:Int64;
  @:id(2) public var name:String;
  @:id(3) public var links:Array<String>;
  @:id(4) public var joints:Array<String>;

  public function new(?robotId:Int64 = null,
      name:String = "",
      ?links:Array<String> = null,
      ?joints:Array<String> = null) {
    this.robotId = robotId ?? std.Int64.ofInt(0);
    this.name = name;
    this.links = links ?? [];
    this.joints = joints ?? [];
  }
}
