package robotkit.protocol;

/** Native path lifecycle action: 1=HOLD, 2=RESUME, 3=ABORT, 4=FEED_OVERRIDE. */
@:wire class PathControl {
  @:id(1) public var robotId:Int64;
  @:id(2) public var action:Int;

  @:id(3) public var feedScale:Float;

  public function new(?robotId:Int64, ?action:Int = 0, ?feedScale:Float = 1) {
    this.robotId = robotId == null ? std.Int64.ofInt(0) : robotId;
    this.action = action;
    this.feedScale = feedScale;
  }
}
