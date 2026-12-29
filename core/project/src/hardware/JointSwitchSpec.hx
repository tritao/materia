package materia.hardware;

/** Role played by a physical joint switch. */
@:wire enum SwitchRole {
  @:id(1) Home;
  @:id(2) Limit;
}

/** Physical switch specification on a RobotModel joint, in SI joint coordinates. */
@:wire typedef JointSwitchSpec = {
  @:id(1) var id:String;
  @:id(2) var joint:String;
  @:id(3) var frameId:String;
  @:id(4) var role:SwitchRole;
  @:id(5) var side:Int;
  @:id(6) var trip:Float;
  @:id(7) var hysteresis:Float;
  @:id(8) var repeatability:Float;
  @:id(9) var seed:Int;
  @:id(10) @:optional var driveJoint:Null<String>;
  @:id(11) @:optional var homeAfter:Null<Array<String>>;
  /** A home switch that is also its end's limit once its coordinate is referenced (one input for both). */
  @:id(15) @:optional var limitOnceReferenced:Null<Bool>;
}

/** Geometry-derived switch event on a prismatic assembly joint, in assembly coordinate units. */
@:wire typedef AssemblySwitchSpec = {
  @:id(1) var id:String;
  @:id(2) var joint:String;
  @:id(3) var part:String;
  @:id(4) var connector:String;
  @:id(5) var trigger:String;
  @:id(6) var triggerConnector:String;
  @:id(7) var role:String;
  @:id(8) var side:Int;
  @:id(9) var trip:Float;
  @:id(10) var hysteresis:Float;
  @:id(11) var repeatability:Float;
  @:id(12) var seed:Int;
  @:id(13) @:optional var driveJoint:String;
  /** Home coordinates that must finish before this switch's coordinate can move. */
  @:id(14) @:optional var homeAfter:Array<String>;
  /** A home switch that is also its end's limit once its coordinate is referenced (one input for both). */
  @:id(15) @:optional var limitOnceReferenced:Bool;
}
