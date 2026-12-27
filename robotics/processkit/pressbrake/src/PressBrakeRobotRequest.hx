package processkit.pressbrake;

/** Immutable robot request image; the script and wired robot use the same handshake. */
class PressBrakeRobotRequest {

  public function new(public final requestStroke:Bool = false,
      public final requestClampOnly:Bool = false,
      public final requestOpen:Bool = false,
      public final programStep:Int = 0,
      public final clear:Bool = false,
      public final holding:Bool = false,
      public final faultReset:Bool = false,
      public final safetyReady:Bool = true) {}
}
