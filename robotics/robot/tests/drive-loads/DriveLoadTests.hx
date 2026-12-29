import materia.robot.model.Actuator;
import materia.robot.model.DriveLoads;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;

class DriveLoadTests {
  static var checks = 0;

  static function near(actual:Float, expected:Float, message:String):Void {
    checks++;
    if (Math.abs(actual - expected) > 1e-10) throw '$message: $actual versus $expected';
  }

  public static function main():Void {
    for (ratio in [1.0, 100.0, -100.0]) {
      final model = RobotModel("geared-output");
      final base = model.addLink(Link("base"));
      final output = model.addLink(Link("output"));
      output.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25];
      final joint = model.addJoint(Joint("axis", JointType.Revolute, base, output));
      joint.armature = 0.00003 * ratio * ratio;
      final motor = model.addActuator(Actuator("motor", 2.0, 1000.0,
        Transmission.SimpleTransmission("axis", ratio, 0.0)));
      motor.efficiency = 0.85;
      final load = DriveLoads.forAxis(model, "axis");
      if (load == null) throw "Missing geared output load";
      near(load.mass, 0.25 + joint.armature, "Output load includes reflected armature once");
      near(load.motors[0].rotorInertia, 0.0, "Output body is not a separate rotor");
      near(load.motorTorque(load.motors[0], 0.1, 2.0, 0.0), (0.25 + joint.armature) * 2.0 / (ratio * 0.85),
        "Acceleration torque reflects output inertia back once");
    }
    for (gear in [1.0, 4.0]) {
      final model = RobotModel("coupled-shaft");
      final base = model.addLink(Link("base"));
      final table = model.addLink(Link("table"));
      final rotor = model.addLink(Link("rotor"));
      table.mass = 10.0;
      rotor.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.002];
      final slide = model.addJoint(Joint("slide", JointType.Prismatic, base, table));
      slide.axis = [1.0, 0.0, 0.0];
      final shaft = model.addJoint(Joint("shaft", JointType.Continuous, base, rotor));
      shaft.armature = 0.00003 * gear * gear;
      model.addCoupling(JointCoupling("lead", "slide", "shaft", 20.0, 0.0));
      model.addActuator(Actuator("motor", 2.0, 1000.0, Transmission.SimpleTransmission("shaft", gear, 0.0)));
      final load = DriveLoads.forAxis(model, "slide");
      if (load == null) throw "Missing coupled slide load";
      near(load.mass, 10.0, "Separately driven shaft is excluded from slide mass");
      near(load.motors[0].rotorInertia, (0.002 + shaft.armature) / (gear * gear),
        "Separate shaft inertia uses actuator coordinates");
      near(load.motorTorque(load.motors[0], 0.1, 2.0, 0.0),
        10.0 * 2.0 / (20.0 * gear) + (0.002 + shaft.armature) * 20.0 * 2.0 / gear,
        "Separate shaft and slide loads each contribute once");
    }
    println('Drive inertia coordinates: $checks checks passed');
  }
}
