package materia.robot.protocol;

/** Optional field initializer for a Welcome wire message. */
typedef WelcomeInit = {
  ?protocolVersion:Int,
  ?serverName:String,
  ?sessionId:Int64,
  ?robotId:Int64,
  ?controlGranted:Bool,
  ?leaseId:Int64,
  ?leaseTimeoutMs:Int,
  ?capabilities:Array<String>,
  ?identity:String,
  ?permissions:Array<String>
}

@:wire class Welcome {
  @:id(1) public var protocolVersion:Int;
  @:id(2) public var serverName:String;
  @:id(3) public var sessionId:Int64;
  @:id(4) public var robotId:Int64;
  @:id(5) public var controlGranted:Bool;
  @:id(6) public var leaseId:Int64;
  @:id(7) public var leaseTimeoutMs:Int;
  @:id(8) public var capabilities:Array<String>;

  @:id(9) public var identity:String;
  @:id(10) public var permissions:Array<String>;

  public function new(?init:WelcomeInit) {
    this.identity = init?.identity ?? "";
    this.permissions = init?.permissions?.copy() ?? [];
    this.protocolVersion = init?.protocolVersion ?? RobotFrame.VERSION;
    this.serverName = init?.serverName ?? "robotd";
    this.sessionId = init?.sessionId ?? std.Int64.ofInt(0);
    this.robotId = init?.robotId ?? std.Int64.ofInt(0);
    this.controlGranted = init?.controlGranted ?? false;
    this.leaseId = init?.leaseId ?? std.Int64.ofInt(0);
    this.leaseTimeoutMs = init?.leaseTimeoutMs ?? 0;
    this.capabilities = init?.capabilities ?? [];
  }
}
