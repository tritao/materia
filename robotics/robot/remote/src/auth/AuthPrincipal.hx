package materia.robot.auth;
/** Authenticated identity and independent authorization grants. */
class AuthPrincipal {
  public final mayObserve:Bool;
  public final mayCommand:Bool;
  public final mayDeploy:Bool;
  internal function new(public final identity:String, permissions:Array<String>) {
    mayObserve = permissions.contains("observe");
    mayCommand = permissions.contains("command");
    mayDeploy = permissions.contains("deployment");
  }
}
