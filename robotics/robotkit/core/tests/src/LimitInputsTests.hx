import robotkit.model.Joint;
import robotkit.model.JointSwitch;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.RobotModelCodec;
import robotkit.runtime.LimitInputs;

/** Limit inputs: a plain limit trips at any time, a home that is also a limit only once its joint is referenced. */
class LimitInputsTests {
  public static function run():Void {
    var homeAndLimit = new JointSwitch("homeX", "x", "frameX", "home", -1, -0.001, 0.0002, 0.00002, 1, null, null,
      true);
    var farLimit = new JointSwitch("limitX", "x", "frameX", "limit", 1, 0.5, 0.0002, 0.00002, 1);
    var plainHome = new JointSwitch("homeY", "y", "frameY", "home", -1, -0.001, 0.0002, 0.00002, 1);
    var inputs = new LimitInputs([homeAndLimit, farLimit, plainHome], id -> id == "x" ? 0 : id == "y" ? 1 : -1);
    check(inputs.joint("homeX") == 0 && inputs.joint("limitX") == 0, "both of x's switches drive its limit input");
    check(inputs.joint("homeY") == null, "a home that is not a limit drives no limit input");
    var tripped = new Map<String, Bool>();
    function isTripped(id:String):Bool return tripped.exists(id);
    var referenced = false;
    function isReferenced(joint:Int):Bool return referenced;
    tripped.set("homeX", true);
    check(!inputs.active(0, isTripped, isReferenced),
      "the shared home is the switch homing seeks, not a limit, before referencing");
    referenced = true;
    check(inputs.active(0, isTripped, isReferenced), "once referenced the shared home stops motion");
    inputs.allowHomeRelease("homeX");
    check(!inputs.active(0, isTripped, isReferenced), "a freshly latched shared home can pull off");
    tripped.set("limitX", true);
    check(inputs.active(0, isTripped, isReferenced), "the far limit remains active during home pull-off");
    tripped.remove("limitX");
    tripped.remove("homeX");
    check(!inputs.active(0, isTripped, isReferenced), "release rearms the shared home limit");
    tripped.set("homeX", true);
    check(inputs.active(0, isTripped, isReferenced), "the next shared-home trip stops motion");
    tripped.remove("homeX");
    referenced = false;
    tripped.set("limitX", true);
    check(inputs.active(0, isTripped, isReferenced), "a plain limit trips before referencing too");
    var refused = false;
    try new JointSwitch("bad", "x", "frameX", "limit", 1, 0.5, 0.0002, 0.00002, 1, null, null, true)
    catch (_:Exception) refused = true;
    check(refused, "only a home switch can also be its end's limit");

    // The flag survives the model's codec; a switch without it encodes as before.
    var model = new RobotModel("limits");
    var base = model.addLink(new Link("base")), carriage = model.addLink(new Link("carriage"));
    model.addJoint(new Joint("x", JointType.Prismatic, base, carriage));
    model.addFrame(new robotkit.model.Frame("frameX", base));
    model.addSwitch(homeAndLimit);
    model.addSwitch(farLimit);
    var decoded = RobotModelCodec.decode(RobotModelCodec.encode(model));
    check(decoded.switches.length == 2 && decoded.switches[0].limitOnceReferenced
      && !decoded.switches[1].limitOnceReferenced, "the model codec keeps which home is also a limit");
    println("Limit input tests passed");
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "Limit inputs: " + message;
  }
}
