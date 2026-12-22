package tests;

import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;
import std.Int64;

/** Simulation pulse counters follow the device's nearest-step rule, including signed mappings. */
class StepperQuantizationTests {
  public static function run():Int {
    var assertions = 0;
    for (scale in [16.0, -16.0, 1024.0, -1024.0]) for (offset in [0.0, 0.25]) {
      var model = new RobotModel("quantized shaft");
      var base = model.addLink(new Link("base")), rotor = model.addLink(new Link("rotor"));
      var joint = model.addJoint(new Joint("shaft", JointType.Revolute, base, rotor));
      joint.limits = new JointLimits(-2, 2);
      var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
      blueprint.joints[0].stepperStepsPerUnit = scale;
      blueprint.joints[0].stepperOffset = offset;
      var harness = new SimulationHarness(0.001);
      try {
        var runtime = harness.simulation.addRobot(blueprint);
        var tick = 0, sequence = 0;
        var rawTargets = [-2.5, -1.5, -0.51, -0.5, -0.49, -1e-12, 0.0, 1e-12, 0.49, 0.5, 0.51, 1.5, 2.5];
        var expected = [-3, -2, -1, -1, 0, 0, 0, 0, 0, 1, 1, 2, 3];
        for (i in 0...rawTargets.length) {
          var target = (rawTargets[i] - offset) / scale;
          runtime.submitPosition(0, target, ++sequence);
          for (_ in 0...20) harness.step(Int64.ofInt(++tick));
          var actual = runtime.snapshot().q.get(0);
          var wanted = (expected[i] - offset) / scale;
          var numerical = 64 * 2.220446049250313e-16 / Math.abs(scale);
          if (Math.abs(actual - wanted) > numerical)
            throw 'Nearest-step simulation mismatch: scale=$scale offset=$offset raw=${rawTargets[i]} actual=$actual wanted=$wanted';
          assertions++;
          if (Math.abs(actual - target) > 0.5 / Math.abs(scale) + numerical)
            throw "Simulation exceeded the device's half-step quantization bound";
          assertions++;
        }
      } catch (error:Exception) {
        harness.dispose();
        throw error;
      }
      harness.dispose();
    }
    println('Stepper quantization passed ($assertions assertions)');
    return assertions;
  }
}
