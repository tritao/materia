import robotkit.model.Actuator;
import robotkit.model.DriveLoads;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;

class DriveLoadTests {
  static var checks = 0;

  static function near(actual:Float, expected:Float, message:String):Void {
    checks++;
    if (Math.abs(actual - expected) > 1e-10) throw '$message: $actual versus $expected';
  }

  public static function main():Void {
    for (ratio in [1.0, 100.0, -100.0]) {
      var model = new RobotModel("geared-output");
      var base = model.addLink(new Link("base")), output = model.addLink(new Link("output"));
      output.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25];
      var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, output));
      joint.armature = 0.00003 * ratio * ratio;
      var motor = model.addActuator(new Actuator("motor", 2.0, 1000.0,
        Transmission.SimpleTransmission("axis", ratio, 0.0)));
      motor.efficiency = 0.85;
      var load = DriveLoads.forAxis(model, "axis");
      if (load == null) throw "Missing geared output load";
      near(load.mass, 0.25 + joint.armature, "Output load includes reflected armature once");
      near(load.motors[0].rotorInertia, 0.0, "Output body is not a separate rotor");
      near(load.motorTorque(load.motors[0], 0.1, 2.0, 0.0), (0.25 + joint.armature) * 2.0 / (ratio * 0.85),
        "Acceleration torque reflects output inertia back once");
    }
    for (gear in [1.0, 4.0]) {
      var model = new RobotModel("coupled-shaft");
      var base = model.addLink(new Link("base")),
        table = model.addLink(new Link("table")),
        rotor = model.addLink(new Link("rotor"));
      table.mass = 10.0;
      rotor.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.002];
      var slide = model.addJoint(new Joint("slide", JointType.Prismatic, base, table));
      slide.axis = [1.0, 0.0, 0.0];
      var shaft = model.addJoint(new Joint("shaft", JointType.Continuous, base, rotor));
      shaft.armature = 0.00003 * gear * gear;
      model.addCoupling(new JointCoupling("lead", "slide", "shaft", 20.0, 0.0));
      model.addActuator(new Actuator("motor", 2.0, 1000.0, Transmission.SimpleTransmission("shaft", gear, 0.0)));
      var load = DriveLoads.forAxis(model, "slide");
      if (load == null) throw "Missing coupled slide load";
      near(load.mass, 10.0, "Separately driven shaft is excluded from slide mass");
      near(load.motors[0].rotorInertia, (0.002 + shaft.armature) / (gear * gear),
        "Separate shaft inertia uses actuator coordinates");
      near(load.motorTorque(load.motors[0], 0.1, 2.0, 0.0),
        10.0 * 2.0 / (20.0 * gear) + (0.002 + shaft.armature) * 20.0 * 2.0 / gear,
        "Separate shaft and slide loads each contribute once");
    }
    Sys.println('Drive inertia coordinates: $checks checks passed');
  }
}
