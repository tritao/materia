package tests;
import robotkit.auth.RobotAuthorization;
class RobotAuthorizationTests {
  static var assertions:Int = 0;
  static function check(value:Bool):Void {
    assertions++;
    if (!value) throw "Robot authorization contract failed";
  }
  static function refused(call:() -> Void):Bool {
    try call() catch (_:Exception) return true;
    return false;
  }
  public static function run():Int {
    assertions = 0;
    var path = std.fs.Files.workingDirectory().toString() + "/robotics/robotkit/tests/fixtures/authorization.json";
    if (!std.fs.Files.metadata(path).isOk()) {
      path = std.fs.Files.workingDirectory().toString()
        + "/fixtures/authorization.json";
    }
    var auth = new RobotAuthorization(path);
    var observer = auth.authenticate("test-observer", "robotkit-test-observer-token-0001");
    var controller = auth.authenticate("test-controller", "robotkit-test-controller-token-0001");
    var deployer = auth.authenticate("test-deployer", "robotkit-test-deployer-token-0001");
    check(observer.mayObserve && !observer.mayCommand && !observer.mayDeploy);
    check(controller.mayObserve && controller.mayCommand && !controller.mayDeploy);
    check(deployer.mayObserve && !deployer.mayCommand && deployer.mayDeploy);
    check(refused(() -> auth.authenticate("test-observer", "robotkit-test-controller-token-0001")));
    check(refused(() -> auth.authenticate("unknown", "robotkit-test-observer-token-0001")));
    check(refused(() -> auth.authenticate("", "")));
    check(refused(() -> auth.deploymentPath(controller, "bench")));
    check(refused(() -> auth.deploymentPath(observer, "bench")));
    check(refused(() -> auth.deploymentPath(deployer, "../escape")));
    check(auth.deploymentPath(deployer, "bench").endsWith("device-deployment/deployment.json"));
    check(refused(() -> new RobotAuthorization("")));
    return assertions;
  }
}
