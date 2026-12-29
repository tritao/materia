package tests;

import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import std.Int64;

/** Simulation pulse counters follow the device's nearest-step rule, including signed mappings. */
class StepperQuantizationTests {
  public static function run():Int {
    var assertions = 0;
    for (scale in [16.0, -16.0, 1024.0, -1024.0]) {
      for (offset in [0.0, 0.25]) {
        final model = RobotModel("quantized shaft");
        final base = model.addLink(Link("base"));
        final rotor = model.addLink(Link("rotor"));
        final joint = model.addJoint(Joint("shaft", JointType.Revolute, base, rotor));
        joint.limits = JointLimits(-2, 2);
        final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
        blueprint.joints[0].stepperStepsPerUnit = scale;
        blueprint.joints[0].stepperOffset = offset;
        final harness = SimulationHarness(0.001);
        defer harness.dispose();
        final runtime = harness.simulation.addRobot(blueprint);
        var tick = 0;
        var sequence = 0;
        final rawTargets = [-2.5, -1.5, -0.51, -0.5, -0.49, -1e-12, 0.0, 1e-12, 0.49, 0.5, 0.51, 1.5, 2.5];
        final expected = [-3, -2, -1, -1, 0, 0, 0, 0, 0, 1, 1, 2, 3];
        for (i in 0...rawTargets.length) {
          final target = (rawTargets[i] - offset) / scale;
          runtime.submitPosition(0, target, ++sequence);
          for (_ in 0...20) harness.step(Int64.ofInt(++tick));
          final actual = runtime.snapshot().q.get(0);
          final wanted = (expected[i] - offset) / scale;
          final numerical = 64 * 2.220446049250313e-16 / Math.abs(scale);
          if (Math.abs(actual - wanted) > numerical)
            throw 'Nearest-step simulation mismatch: scale=$scale offset=$offset raw=${rawTargets[i]} actual=$actual wanted=$wanted';
          assertions++;
          if (Math.abs(actual - target) > 0.5 / Math.abs(scale) + numerical)
            throw "Simulation exceeded the device's half-step quantization bound";
          assertions++;
        }
      }
    }
    println('Stepper quantization passed ($assertions assertions)');
    return assertions;
  }
}
