import machinekit.process.pressbrake.PressRamBraking;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.HydraulicDrive;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;

class PressRamBrakingTests {
  static var assertions = 0;

  public static function main():Void run();

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-8, message);

  static function rejects(work:Void->Void, message:String):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, message);
  }

  static function model():RobotModel {
    var model = new RobotModel("coupled-ram"), base = model.addLink(new Link("base"));
    for (i in 0...2) {
      var link = model.addLink(new Link('rod$i'));
      link.mass = i == 0 ? 160 : 12;
      var joint = model.addJoint(new Joint('Y$i', Prismatic, base, link));
      joint.armature = 1;
      var hydraulic = new HydraulicDrive(0.16, 0.1, 0.1, 10e6, "hydraulic-supply", 0.08, 0.008, 0.07, 0.0685, "A", "B",
        1);
      var actuator = new Actuator('cylinder$i', hydraulic.extensionForce(), hydraulic.ratedSpeed,
        SimpleTransmission(joint.id, 1, 0));
      actuator.drive = hydraulic;
      model.addActuator(actuator);
    }
    model.addCoupling(new JointCoupling("ram-sync", "Y0", "Y1", 1, 0));
    return model;
  }

  public static function run():Void {
    assertions = 0;
    var source = model(), facts = PressRamBraking.of(source, "Y0");
    near(facts.movingMassKg, 174, "both rods and armatures contribute moving inertia");
    near(facts.neutralForceN, 2 * 201061.92982974676, "closed centre uses both cylinder force ceilings");
    near(facts.returnSpeedMmPerSecond, 70, "SI return speed converts once to millimetres");
    var members = facts.joints();
    members.pop();
    check(facts.joints().length == 2, "membership is immutable to callers");
    var expected = 70 * (0.02 + 0.0001) + 0.07 * 0.07 * 174 / (2 * (facts.neutralForceN - 174 * 9.81 - 5000)) * 1000
      + 0.05;
    near(facts.stopTravelMm(70, 0.02, 0.0001, 9.81, 5000, 0.05), expected,
      "travel includes delay, pressure braking, integration and measurement uncertainty");
    rejects(() -> {
      facts.stopTravelMm(69, 0.02, 0.0001, 9.81, 0, 0);
    }, "speed upper bound cannot omit commanded return speed");
    rejects(() -> {
      facts.stopTravelMm(70, 0.02, 0, 9.81, 0, 0);
    }, "integration interval must be positive");
    rejects(() -> {
      facts.stopTravelMm(70, 0.02, 0.001, 9.81, facts.neutralForceN, 0);
    }, "nonpositive net braking is rejected");
    rejects(() -> {
      facts.stopTravelMm(70, Math.NaN, 0.001, 0, 0, 0);
    }, "unknown delay is rejected");
    rejects(() -> {
      facts.stopTravelMm(70, 0.02, 0.001, 0, -1, 0);
    }, "negative adverse force is rejected");
    source.actuators[0].transmission = SimpleTransmission("Y0", 1000, 0);
    near(PressRamBraking.of(source, "Y0").neutralForceN, facts.neutralForceN,
      "assembly unit conversion does not multiply SI cylinder force");
    source.addCoupling(new JointCoupling("cycle", "Y1", "Y0", 1, 0));
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "a coupling cycle has no independent ram coordinate");
    source.couplings.pop();
    source.floatingBase = true;
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "floating support is outside the reduced model");
    source.floatingBase = false;
    source.couplings[0].stiffness = 100;
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "compliance cannot silently become rigid");
    source.couplings[0].stiffness = 0;
    source.couplings[0].backlash = 0.001;
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "lost motion cannot silently become rigid");
    source.couplings[0].backlash = 0;
    source.joints[1].axis = [1, 0, 0];
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "misaligned cylinders cannot share a scalar inertia");
    source.joints[1].axis = [0, 0, 1];
    source.actuators.pop();
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "an unpowered follower cannot contribute braking force");
    source = model();
    var payload = source.addLink(new Link("punch"));
    payload.mass = 5;
    source.addJoint(new Joint("punch-seat", Fixed, source.links[1], payload));
    near(PressRamBraking.of(source, "Y0").movingMassKg, 179, "fixed tooling contributes moving mass");
    source = model();
    var articulated = source.addLink(new Link("articulated"));
    source.addJoint(new Joint("hinge", Revolute, source.links[1], articulated));
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "articulated carried inertia needs another model");
    source = model();
    source.links[1].mass = Math.NaN;
    rejects(() -> {
      PressRamBraking.of(source, "Y0");
    }, "unknown mass cannot produce a finite braking proof");
    println('Press ram braking tests passed ($assertions assertions)');
  }
}
