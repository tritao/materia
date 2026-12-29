import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.CylinderDrive;
import materia.robot.model.ActuatorDrive.HydraulicDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.CylinderControl;
import materia.robot.runtime.RobotRuntimeCompiler;
import std.bytes.Bytes;

/** Hydraulic process data stays typed from SI force geometry to its execution blueprint. */
class HydraulicModelTests {
  static var assertions:Int = 0;
  public static function main():Void run();
  static function drive(home:Float = 0, sign:Float = 1):HydraulicDrive return HydraulicDrive({
    bore: 0.160,
    rod: 0.100,
    stroke: 0.100
  },
    10e6,
    {
      approachSpeed: 0.080,
      workingSpeed: 0.008,
      returnSpeed: 0.070,
      changePoint: 0.0685
    },
    {
      supply: "supply",
      channelA: "valve/coilA",
      channelB: "valve/coilB",
      extendSign: sign
    },
    home);
  static function model(home:Float = 0, type:JointType = JointType.Prismatic):RobotModel {
    final result = RobotModel("hydraulic-reference");
    final base = result.addLink(Link("base"));
    final ram = result.addLink(Link("ram"));
    final joint = result.addJoint(Joint("ram", type, base, ram));
    joint.limits.lower = home;
    joint.limits.upper = home + 0.1;
    final hydraulic = drive(home);
    final actuator = Actuator("cylinder",
      hydraulic.extensionForce(),
      hydraulic.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = hydraulic;
    result.addActuator(actuator);
    return result;
  }
  public static function run():Void {
    assertions = 0;
    forceAndBlueprint();
    processPlanning();
    savedDrive();
    invalidBindings();
    passiveOwnership();
    println('Hydraulic model tests passed ($assertions assertions)');
  }
  static function forceAndBlueprint():Void {
    final hydraulic = drive();
    near(hydraulic.extensionForce(), 201061.92982974676, "full-bore force in N");
    near(hydraulic.retractionForce(), 122522.11349000193, "annular force in N");
    near(hydraulic.extensionSpeed(0.068499), 0.08, "approach before change point");
    near(hydraulic.extensionSpeed(0.0685), 0.008, "working at change point");
    near(hydraulic.returningSpeed(), 0.07, "return speed in m/s");
    cylinderCapability(hydraulic);
    final source = model();
    final blueprint = RobotRuntimeCompiler.compile(source, RobotProfile());
    check(blueprint.cylinderDrives.length == 1 && blueprint.channels.length == 2,
      "one shared process binding and two coils");
    for (channel in blueprint.channels) {
      check(!channel.keepOnStop,
        "hydraulic stop de-energizes the closed-centre valve");
    }
    final binding = blueprint.cylinderDrives[0];
    check(binding.control == CylinderControl.FlowLimited, "hydraulic binding selects flow control");
    near(binding.extensionForce, hydraulic.extensionForce(), "compiled extension force");
    near(binding.retractionForce, hydraulic.retractionForce(), "compiled return force");
    near(binding.approachSpeed, 0.08, "compiled approach speed");
    near(binding.workingSpeed, 0.008, "compiled working speed");
    near(binding.returnSpeed, 0.07, "compiled return speed");
    near(binding.changePoint, 0.0685, "compiled change travel");
  }
  static function processPlanning():Void {
    final source = model();
    final effort = source.actuators[0].planningEffort();
    final rate = source.actuators[0].planningRate();
    check(effort == null && rate == null, "hydraulic process joints do not enter motion planning");
  }
  static function cylinderCapability(hydraulic:HydraulicDrive):Void {
    cylinderForce(hydraulic.cylinder(), hydraulic.extensionForce());
  }
  static function cylinderForce(cylinder:Null<CylinderDrive>, expected:Float):Void {
    if (cylinder == null) throw "Hydraulic drive lost its cylinder capability";
    near(cylinder.extensionForce(), expected, "shared cylinder capability");
  }
  static function savedDrive():Void {
    final hydraulic = drive();
    final source = model();
    final encoded = RobotModelCodec.encode(source);
    final restored = RobotModelCodec.decode(encoded);
    final restoredDrive = restored.actuators[0].drive;
    if (restoredDrive == null) throw "Saved hydraulic actuator lost its drive";
    final restoredHydraulic = restoredDrive.hydraulic();
    if (restoredHydraulic == null) throw "Saved hydraulic actuator lost its typed hydraulic data";
    check(restored.schemaVersion == RobotModel.CURRENT_VERSION && restoredDrive.kind() == "hydraulic",
      "one current RobotModel format");
    near(restoredHydraulic.changePoint, 0.0685, "saved phase boundary");
    near(restoredHydraulic.extensionForce(), hydraulic.extensionForce(), "saved pressure-area force");
    check(restoredHydraulic.channelA == "valve/coilA" && restoredHydraulic.channelB == "valve/coilB",
      "saved valve channels");
    final text = encoded.toString();
    check(text.contains('"1:schemaVersion",' + RobotModel.CURRENT_VERSION),
      "serialized current version");
    check(text.contains('"3:Cylinder"'), "shared saved cylinder wire shape");
    for (version in 9...materia.robot.model.RobotModel.CURRENT_VERSION) {
      final old = Bytes.ofString(text.replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION,
        '"1:schemaVersion",' + version));
      reject(() -> {
        RobotModelCodec.decode(old);
      }, "older RobotModel rejected");
    }
  }
  static function invalidBindings():Void {
    final posed = RobotRuntimeCompiler.compile(model(-0.025), RobotProfile());
    near(posed.cylinderDrives[0].retractedPosition, -0.025, "edited placement preserves the retracted coordinate");
    final shortGuide = model();
    shortGuide.joints[0].limits.upper = 0.099;
    diagnosed(shortGuide, "RK_HYDRAULIC_TRAVEL");
    final wrongHome = model();
    wrongHome.joints[0].limits.lower = 0.01;
    wrongHome.joints[0].limits.upper = 0.11;
    diagnosed(wrongHome, "RK_HYDRAULIC_HOME");
    final rotating = model(0, JointType.Revolute);
    diagnosed(rotating, "RK_CYLINDER_JOINT");
    reject(() -> {
      HydraulicDrive({bore: 0.16, rod: 0.1, stroke: 0.1}, 10e6, {
        approachSpeed: 0.08,
        workingSpeed: 0,
        returnSpeed: 0.07,
        changePoint: 0.0685
      }, {
        supply: "supply",
        channelA: "A",
        channelB: "B",
        extendSign: 1
      });
    }, "zero working speed");
    reject(() -> {
      HydraulicDrive({bore: 0.16, rod: 0.1, stroke: 0.1}, 10e6, {
        approachSpeed: 0.08,
        workingSpeed: 0.008,
        returnSpeed: 0.07,
        changePoint: 0.101
      }, {
        supply: "supply",
        channelA: "A",
        channelB: "B",
        extendSign: 1
      });
    }, "change point outside stroke");
    reject(() -> {
      HydraulicDrive({bore: 0.16, rod: 0.1, stroke: 0.1}, 10e6, {
        approachSpeed: 0.08,
        workingSpeed: 0.008,
        returnSpeed: 0.07,
        changePoint: 0.0685
      }, {
        supply: "supply",
        channelA: "A",
        channelB: "A",
        extendSign: 1
      });
    }, "coils need distinct channels");
  }
  static function passiveOwnership():Void {
    final source = model();
    source.joints[0].passive = true;
    diagnosed(source, "RK_PASSIVE_ACTUATOR");
    reject(() -> {
      RobotModelCodec.encode(source);
    }, "passive joint cannot retain a cylinder actuator");
    source.actuators.truncate(0);
    final restored = RobotModelCodec.decode(RobotModelCodec.encode(source));
    check(restored.joints[0].passive, "saved passive ownership");
    final blueprint = RobotRuntimeCompiler.compile(restored, RobotProfile());
    check(blueprint.joints[0].passive && blueprint.cylinderDrives.length == 0,
      "passive ownership reaches runtime without a drive");
    source.joints[0].passive = false;
    final controlled = RobotModelCodec.decode(RobotModelCodec.encode(source));
    check(!controlled.joints[0].passive, "ordinary joints retain host ownership");
  }
  static function diagnosed(model:RobotModel, code:String):Void {
    var found = false;
    for (diagnostic in RobotRuntimeCompiler.validate(model,
      RobotProfile())) {
      if (diagnostic.code == code) found = true;
    }
    check(found, 'missing $code diagnosis');
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.isFinite(actual)
    && Math.abs(actual - expected) <= 1e-9 * Math.max(1, Math.abs(expected)),
    message);
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function reject(action:() -> Void, message:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, message);
  }
}
