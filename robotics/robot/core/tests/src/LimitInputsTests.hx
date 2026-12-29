import materia.robot.model.Joint;
import materia.robot.model.JointSwitch;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.runtime.LimitInputs;

/** Limit inputs: a plain limit trips at any time, a home that is also a limit only once its joint is referenced. */
class LimitInputsTests {
  public static function run():Void {
    final homeAndLimit = JointSwitch("homeX", "x", "frameX", "home", {
      side: -1,
      trip: -0.001,
      hysteresis: 0.0002,
      repeatability: 0.00002
    }, {
      seed: 1,
      limitOnceReferenced: true
    });
    final farLimit = JointSwitch("limitX", "x", "frameX", "limit", {
      side: 1,
      trip: 0.5,
      hysteresis: 0.0002,
      repeatability: 0.00002
    }, {seed: 1});
    final plainHome = JointSwitch("homeY", "y", "frameY", "home", {
      side: -1,
      trip: -0.001,
      hysteresis: 0.0002,
      repeatability: 0.00002
    }, {seed: 1});
    final inputs = LimitInputs([homeAndLimit, farLimit, plainHome],
      id -> if (id == "x") 0 else if (id == "y") 1 else -1);
    check(inputs.joint("homeX") == 0 && inputs.joint("limitX") == 0, "both of x's switches drive its limit input");
    check(inputs.joint("homeY") == null, "a home that is not a limit drives no limit input");
    final tripped = Map<String, Bool>();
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
    try JointSwitch("bad", "x", "frameX", "limit", {
      side: 1,
      trip: 0.5,
      hysteresis: 0.0002,
      repeatability: 0.00002
    }, {
      seed: 1,
      limitOnceReferenced: true
    })
    catch (_:Exception) refused = true;
    check(refused, "only a home switch can also be its end's limit");

    // The flag survives the model's codec; a switch without it encodes as before.
    final model = RobotModel("limits");
    final base = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    model.addJoint(Joint("x", JointType.Prismatic, base, carriage));
    model.addFrame(materia.robot.model.Frame("frameX", base));
    model.addSwitch(homeAndLimit);
    model.addSwitch(farLimit);
    final decoded = RobotModelCodec.decode(RobotModelCodec.encode(model));
    check(decoded.switches.length == 2 && decoded.switches[0].limitOnceReferenced
      && !decoded.switches[1].limitOnceReferenced, "the model codec keeps which home is also a limit");
    println("Limit input tests passed");
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "Limit inputs: " + message;
  }
}
