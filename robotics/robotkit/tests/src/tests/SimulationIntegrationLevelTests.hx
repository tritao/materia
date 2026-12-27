package tests;

import nativekit.sim.SimulationFidelity;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.ServoDrive;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationSpace;

/** One immutable model, with integration requirements selected by actual session layers. */
@:access(robotkit.simulation.SimulationSpace)
class SimulationIntegrationLevelTests {
  public static function main():Void {
    run(true);
    println("Simulation integration levels: PASS");
  }

  public static function run(includeMujoco:Bool = false):Void {
    final model = RobotModel("integration level");
    final base = model.addLink(Link("base"));
    final load = model.addLink(Link("load"));
    final joint = model.addJoint(Joint("joint", JointType.Revolute, base, load));
    joint.armature = 0.001;
    final actuator = Actuator("servo", 10.0, 100.0, SimpleTransmission("joint", 1.0, 0.0)) {
      drive = ServoDrive(5.0, 10.0, 50.0, 100.0, 0.001, 4096),
      servoStiffness = 10000.0,
      servoDamping = 200.0,
      positionLoopRate = 4000.0
    };
    model.addActuator(actuator);
    checkLevels(RobotRuntimeCompiler.compile(model, robotkit.profile.RobotProfile()), includeMujoco, 3);
    final piston = model.addLink(Link("piston"));
    piston.mass = 0.01;
    piston.inertiaTensor = [1e-6, 0.0, 0.0, 0.0, 1e-6, 0.0, 0.0, 0.0, 1e-6];
    final slide = model.addJoint(Joint("cylinder", JointType.Prismatic, base, piston));
    slide.limits = robotkit.model.JointLimits(0.0, 0.02, 0.2);
    slide.limits.overtravel = 0.0001;
    // Authored compliant stop: tc=sqrt(m*cushion/F)/2; MuJoCo resolves tc in two steps.
    final stopStep = Math.sqrt(0.01 * 0.0001 / (600000.0 * Math.PI * 0.02 * 0.02 / 4.0)) / 4.0;
    slide.limitTimeConstant = 2.0 * stopStep;
    final pneumatic = Actuator("cylinder", null, null, SimpleTransmission("cylinder", 1.0, 0.0));
    pneumatic.drive = robotkit.model.ActuatorDrive.PneumaticDrive({bore: 0.02, rod: 0.008, stroke: 0.02},
      0.2,
      600000.0,
      {
        supply: "air",
        channelA: "extend",
        channelB: "retract",
        normallyToA: true,
        extendSign: 1.0
      });
    model.addActuator(pneumatic);
    final blueprint = RobotRuntimeCompiler.compile(model, robotkit.profile.RobotProfile());
    checkLevels(blueprint, includeMujoco, Math.ceil(0.01 / stopStep));
  }

  static function checkLevels(blueprint:robotkit.runtime.RobotRuntimeBlueprint,
      includeMujoco:Bool, stopSteps:Int):Void {
    final levels = includeMujoco ? [
      SimulationFidelity.Test,
      SimulationFidelity.Ideal,
      SimulationFidelity.Physical
    ] : [SimulationFidelity.Test];
    for (level in levels) {
      final space = SimulationSpace.create(level == SimulationFidelity.Test
        ? SimulationSpace.DETERMINISTIC : SimulationSpace.MUJOCO,
        0.01,
        3,
        {fidelity: level});
      defer space.dispose();
      space.requireDrives(blueprint);
      space.requireStops(blueprint);
      var expected = level == SimulationFidelity.Test ? 3 : stopSteps;
      if (level == SimulationFidelity.Physical) expected = Math.max(40, expected).toInt();
      if (space.requiredSubsteps != expected)
        throw 'Level $level requires ${space.requiredSubsteps} steps, expected $expected';
      if (space.session.fidelity != level) throw "Selecting integration must not change the session's fidelity";
    }
  }
}
