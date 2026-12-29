package materia.process.pressbrake;

/** Optional overrides for a `PressBrakeRobotRequest`; omitted fields default to a safe idle image. */
typedef PressBrakeRobotRequestOptions = {
  ?requestStroke:Bool,
  ?requestClampOnly:Bool,
  ?requestOpen:Bool,
  ?programStep:Int,
  ?clear:Bool,
  ?holding:Bool,
  ?faultReset:Bool,
  ?safetyReady:Bool
}

/** Immutable robot request image; the script and wired robot use the same handshake. */
class PressBrakeRobotRequest {
  public final requestStroke:Bool;
  public final requestClampOnly:Bool;
  public final requestOpen:Bool;
  public final programStep:Int;
  public final clear:Bool;
  public final holding:Bool;
  public final faultReset:Bool;
  public final safetyReady:Bool;

  public function new(?options:PressBrakeRobotRequestOptions) {
    requestStroke = options?.requestStroke ?? false;
    requestClampOnly = options?.requestClampOnly ?? false;
    requestOpen = options?.requestOpen ?? false;
    programStep = options?.programStep ?? 0;
    clear = options?.clear ?? false;
    holding = options?.holding ?? false;
    faultReset = options?.faultReset ?? false;
    safetyReady = options?.safetyReady ?? true;
  }
}
