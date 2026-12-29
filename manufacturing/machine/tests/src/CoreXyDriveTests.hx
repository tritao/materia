import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.model.DriveLoads;
import materia.robot.model.SteadyLoads;

/**
 * The CoreXY plotter's drives in the robot model: each motor follows both axes, and each axis is bound
 * by both motors, which share their force between the axes.
 */
class CoreXyDriveTests {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  public static function run():Void {
    final scene = SceneArtifact.decode(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing CoreXY assembly definition";
    final model = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    final plotter = materia.machine.testing.CoreXyPlotterFixture();
    final beltDescription = plotter.describe();
    final atUpper = plotter.definition();
    for (i in 0...atUpper.joints.length) {
      final joint = atUpper.joints[i];
      if (joint.id == "y") {
        final l = joint.limits;
        atUpper.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: {
            lower: null,
            upper: joint.defaultValue,
            velocity: l.velocity,
            effort: l.effort,
            overtravel: l.overtravel,
            acceleration: l.acceleration,
            jerk: l.jerk,
            rackingTolerance: l.rackingTolerance,
            assumptions: l.assumptions,
            detents: l.detents,
            rest: l.rest
          },
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
      }
    }
    var carriageBelt:Null<materia.machine.motion.transmission.TimingBelt> = null;
    for (member in plotter.components()) {
      if (member.id == "beltA") {
        carriageBelt = cast(member.component,
          materia.machine.motion.transmission.TimingBelt);
      }
    }
    var missingEnvelope = false;
    for (path in beltDescription.machine.beltPaths) {
      if (path.belt == "beltA") {
        if (carriageBelt == null) throw "Missing beltA";
        try materia.machine.motion.transmission.BeltStretch.stiffness(carriageBelt,
          path, "x", "pulleyA",
          atUpper) catch (error:materia.machine.motion.transmission.TransmissionDesignError) missingEnvelope =
          error.message.contains('without limits for joint "y"');
      }
    }
    if (!missingEnvelope)
      throw "A moving belt axis at its upper default must still require a complete stiffness envelope";
    final radius = plotter.pulleyRadius / 1000;
    if (model.couplings.length != 16 || model.actuators.length
      != 2) {
      throw 'the plotter should have 16 belt couplings and two motors, got ${model.couplings.length} and ${model.actuators.length}';
    }
    final errors = model.validate();
    if (errors.length > 0) throw 'the plotter model should validate: $errors';
    // Leaving Y out of a plan must leave its elastic coordinate free, not clamp it.
    final allLoads = DriveLoads.of(model);
    final xOnly = DriveLoads.of(model, null, ["x"]);
    final fullX = [for (load in allLoads) if (load.axis == "x") load][0];
    near(xOnly[0].stiffness, fullX.stiffness, "partial CoreXY stiffness retains omitted free axis", 1e-6);
    near(xOnly[0].backlash, fullX.backlash, "partial CoreXY lost motion retains full Jacobian", 1e-12);
    final fullForces = [for (load in allLoads) load.axis == "x" ? 10.0 : 0.0];
    final fullElastic = allLoads[0].elastic;
    final xOnlyElastic = xOnly[0].elastic;
    if (fullElastic == null || xOnlyElastic == null) throw "Missing CoreXY elastic compliance";
    final fullDeflections = fullElastic.deflections(fullForces);
    near(xOnlyElastic.deflections([10.0])[0],
      fullDeflections[allLoads.indexOf(fullX)],
      "partial CoreXY zero load on omitted axis",
      1e-12);
    final partlyWired = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(model));
    partlyWired.actuators.pop();
    final partialLoads = DriveLoads.of(partlyWired);
    if (partialLoads.length != 2 || partialLoads[0].stiffness != 0 || partialLoads[1].stiffness
      != 0) {
      throw "One bound CoreXY motor must retain two per-axis loads without a singular-matrix throw";
    }
    final partialErrors = partlyWired.validate();
    if (partialErrors.length == 0 || !partialErrors[0].contains("under-actuated"))
      throw 'One bound CoreXY motor needs a design diagnostic: $partialErrors';
    if (!(partlyWired.coupledLimits("x", SteadyLoads()).requireEffort() > 0 && partlyWired.coupledLimits("y",
      SteadyLoads()).requireEffort() > 0)) {
      throw "One bound CoreXY motor still gives per-axis effort limits";
    }
    // Each motor's pulley is the sum of two terms, one per axis, of one pitch radius per radian: 1 / R in radians per metre.
    for (id in ["pulleyA-turn", "pulleyB-turn"]) {
      final terms = [for (coupling in model.couplings) if (coupling.follower == id) coupling];
      if (terms.length != 2 || terms[0].leader == terms[1].leader) throw '$id should follow both axes, got $terms';
      for (term in terms) near(Math.abs(term.ratio), 1 / radius, '$id turns a pitch radius per radian', 1e-6);
    }
    final rate = model.actuators[0].requireRate();
    // The axis's speed is the motor's over the sum of the two terms (the box in which every combination of axis
    // speeds stays inside the motor's): rate / (2 / R).
    for (id in ["x", "y"]) {
      near(model.coupledLimits(id).requireVelocity(),
        rate * radius / 2,
        'axis $id speed from both motors',
        1e-9);
    }
    // Each axis carries half of each motor's force: the load names both motors at a share of a half.
    for (load in DriveLoads.of(model)) {
      if (load.motors.length != 2) throw 'axis ${load.axis} should be carried by both motors';
      for (motor in load.motors) near(motor.share, 0.5, 'axis ${load.axis} takes half of each motor', 1e-12);
    }
    final x = model.coupledLimits("x");
    final y = model.coupledLimits("y");
    if (!(x.requireAcceleration() > y.requireAcceleration() && y.requireAcceleration() > 20 && x.requireAcceleration()
      < 200)) {
      throw 'the carriage should accelerate harder than the gantry it rides on: ${x.requireAcceleration()} against ${y.requireAcceleration()}';
    }
    // A controller's step rate caps the motors, and through them both axes: 16 microsteps at 40 kHz is 78.5 rad/s.
    final binding = DeviceBinding.bind(model, DeviceLayout.forActuators(model), 40000);
    if (binding.channels.length != 2) throw "the plotter's two motors take two channels";
    final pulseCeiling = 40000.0 / materia.robot.runtime.StepTicks.wire(200.0 * 16.0 / (2 * Math.PI));
    near(binding.channels[0].maxRate, pulseCeiling, "the channel exposes the continuous pulse ceiling", 1e-6);
    // The binding chooses the deployed tick spacing directly from pulse limits.
    // Turning rounded channel rates back into ticks would incorrectly halve
    // this full-frequency channel at the f32 boundary.
    if (binding.channels[0].minStepTicks != 1
      || binding.channels[1].minStepTicks != 1) {
      throw "The 40 kHz controller ceiling must retain one tick per step";
    }
    near(binding.model.actuators[0].requireRate(),
      pulseCeiling,
      "the planner retains the full controller pulse ceiling",
      1e-6);
    near(binding.model.coupledLimits("x").requireVelocity(),
      pulseCeiling * radius / 2,
      "the controller pulse ceiling limits both axes",
      1e-9);
    println('corexy plotter drives: motors ${rate.roundTo(1)} rad/s, axes to ${Math.fround(x.requireVelocity() * 1e4) / 10} mm/s, '
      + '${x.requireAcceleration().roundTo(1)} (x) and ${y.requireAcceleration().roundTo(1)} (y) m/s²');
  }
}
