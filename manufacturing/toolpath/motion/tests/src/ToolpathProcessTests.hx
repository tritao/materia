import RobotKitRuntime;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cad.modeling.AssemblyModel;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.JointType;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationHarness;
import std.Int64;
import std.bytes.Bytes;
import materia.toolpath.tool.Tool;

class ToolpathProcessTests extends ToolpathTestSupport {
  public function testPhysicalAssemblyCncBinding():Void {
    final gantry = materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 80, 80));
    final assembly = AssemblyModel();
    gantry.addTo(assembly, "");
    final definition = assembly.definition("physical-gantry");
    final vertices = Bytes.alloc(4 * 24);
    final support = [0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0];
    for (index in 0...support.length) vertices.setDouble(index * 8, support[index]);
    final parts = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      parts: [for (component in definition.definitions) {
        id: component.id, name: component.id,
        red: 0.5, green: 0.5, blue: 0.5, materialId: "steel", materialDensity: 7850.0, volume: 1000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          1000.0,
          0.0,
          0.0,
          0.0,
          1000.0,
          0.0,
          0.0,
          0.0,
          1000.0
        ], vertexCount: 4, indexCount: 0, vertices: vertices, normals: Bytes.alloc(0), indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    final physical = AssemblySimulationBridge.toRobotModel(definition, parts);
    final blueprint = MachineKitRobotCompiler.compileGantry(gantry, 0.1, 0.4);
    check(blueprint.model.joints.length == blueprint.model.couplings.length + 3
      && blueprint.model.actuators.length == 4,
      "physical gantry includes three leaders and four authored motors");
    final gantryCouplings = gantry.definition().couplings;
    if (gantryCouplings == null) throw "Gantry definition has no drive couplings";
    check(blueprint.model.couplings.length == gantryCouplings.length,
      "physical gantry keeps every part-derived drive coupling");
    var hasTenMillimetreVertex = false;
    var linksValid = AssemblySimulationBridge.shapes(physical.model).length > 0;
    for (hull in AssemblySimulationBridge.shapes(physical.model)) {
      if (hull.link < 0 || hull.link >= blueprint.model.links.length) linksValid = false;
      for (value in hull.shape.convexVertices()) {
        if (Math.abs(value - 0.01) < 1e-12) hasTenMillimetreVertex = true;
      }
    }
    check(linksValid && hasTenMillimetreVertex, "physical assembly passes upstream hulls on their links in SI units");
    final cnc = MotionCncRig("work", "x", "y", "z", 0.08);
    final result = ToolpathTestSupport.compileCnc(ToolpathTestSupport.cncBinding(cnc, blueprint),
      cnc,
      "G21 G90 G17\nS12000 M3\nG0 X10 Y10\nF600 G1 X20\nG3 X10 Y20 I-10 J0\nM5\nM2\n",
      [for (_ in blueprint.model.joints) 0.0],
      Int64.ofInt(990));
    check(result.blocks.length > 0, "physical gantry CNC compiles through ProgramCompiler");
    final plans = result.blocks[result.blocks.length - 1].plans;
    final end = plans[plans.length - 1].evaluate(plans[plans.length - 1].durationSeconds).positions;
    final kinematics = AxisKinematics(blueprint);
    near(kinematics.forward(end).x, 0.01, "physical gantry arc ends at X", 1e-5);
    near(kinematics.forward(end).y, 0.02, "physical gantry arc ends at Y", 1e-5);
    final endState = plans[plans.length - 1].evaluate(plans[plans.length - 1].durationSeconds);
    var endSpeed = 0.0;
    for (speed in endState.velocities) endSpeed = Math.max(endSpeed, Math.abs(speed));
    check(endSpeed <= 1e-6, 'physical gantry ends at rest (speed=$endSpeed)');
    final lastSegments = plans[plans.length - 1].segments();
    final terminal = lastSegments[lastSegments.length - 1];
    final terminalSeconds = Int64.toFloat(terminal.durationNs) * 1e-9;
    var terminalSpeed = 0.0;
    for (coefficients in terminal.coefficients) {
      var speed = 0.0;
      for (degree in 1...coefficients.length) {
        speed += degree * coefficients[degree] * Math.pow(terminalSeconds,
          degree - 1);
      }
      terminalSpeed = Math.max(terminalSpeed, Math.abs(speed));
    }
    check(terminalSpeed <= 1e-6, 'physical gantry terminal polynomial ends at rest (speed=$terminalSpeed)');
    var maximumCouplingResidual = 0.0;
    for (block in result.blocks) {
      for (plan in block.plans) {
        for (segment in plan.segments()) {
          for (coupling in blueprint.model.couplings) {
            var leader = -1;
            var follower = -1;
            for (joint in 0...blueprint.model.joints.length) {
              if (blueprint.model.joints[joint].id == coupling.leader) leader = joint;
              if (blueprint.model.joints[joint].id == coupling.follower) follower = joint;
            }
            // Bound the continuous position residual on normalized time [0, 1].
            // Raw coefficients have different units and become large on short spans.
            final seconds = Int64.toFloat(segment.durationNs) * 1e-9;
            var timePower = 1.0;
            var residualBound = 0.0;
            for (degree in 0...segment.coefficients[leader].length) {
              residualBound += Math.abs(segment.coefficients[follower][degree]
                - coupling.ratio * segment.coefficients[leader][degree] - (degree == 0 ? coupling.offset : 0.0))
                * timePower;
              timePower *= seconds;
            }
            maximumCouplingResidual = Math.max(maximumCouplingResidual, residualBound);
          }
        }
      }
    }
    check(maximumCouplingResidual <= 1e-6,
      'physical gantry path preserves coupling polynomial (residual=$maximumCouplingResidual)');
    for (block in result.blocks) {
      for (plan in block.plans) {
        final segments = plan.segments();
        for (first in [0, 75, 150, 225]) {
          if (first < segments.length) {
            final state = plan.evaluate(Int64.toFloat(segments[first].timeFromStartNs) * 1e-9);
            for (coupling in blueprint.model.couplings) {
              var leader = -1;
              var follower = -1;
              for (joint in 0...blueprint.model.joints.length) {
                if (blueprint.model.joints[joint].id == coupling.leader) leader = joint;
                if (blueprint.model.joints[joint].id == coupling.follower) follower = joint;
              }
              check(Math.abs(state.accelerations[follower] - coupling.ratio * state.accelerations[leader]) < 1e-6,
                'physical gantry chunk acceleration follows coupling at $first');
            }
          }
        }
      }
    }
    result.dispose();
    for (channel in ["spindle.speed",
      "spindle.direction"]) {
      blueprint.runtime.channels.push(ProcessChannelDeclaration(channel,
        ProcessEventValue.Analog(0.0)));
    }
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobotAtPose(blueprint.runtime, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0], null);
    final robot = SimulatedRobot("physical-cnc",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    homeGantryFixture(blueprint, runtime, simulationHarness, robot);
    final state = runtime.snapshot();
    final binding = materia.toolpath.motion.ToolpathMotionBinding(cnc.binding,
      ToolpathTestSupport.statedDrives(blueprint),
      state.modelRevision,
      state.calibrationRevision);
    final motion = ManipulatorMotion(robot,
      binding.compiler,
      channel -> channel == "spindle.at_speed" ? EventValue.Digital(true) : null,
      () -> runtime.pollEvents());
    motion.run(ToolpathTestSupport.cncProgram(cnc,
      "G21 G90 G17\nS12000 M3\nG0 X10 Y10\nF600 G1 X20\nG3 X10 Y20 I-10 J0\nM5\nM2\n"));
    for (tick in 0...3000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick));
      if (!motion.running) break;
    }
    check(motion.completed, 'physical assembly CNC completes: ${motion.failure}');
    final finalPose = kinematics.forward(robot.snapshot().positions.toArray());
    near(finalPose.x, 0.01, "physical assembly CNC executes X", 2e-4);
    near(finalPose.y, 0.02, "physical assembly CNC executes Y", 2e-4);
    simulationHarness.dispose();
  }

  public function testCncProgramBinding():Void {
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
      200)),
      0.1,
      0.4);
    final cnc = MotionCncRig("work", "x", "y", "z", 0.08);
    final binding = ToolpathTestSupport.cncBinding(cnc, blueprint);
    check(cnc.binding.travel != null, "CNC binding derives a machine travel envelope");
    var travelError = "";
    try ToolpathTestSupport.compileCnc(binding,
      cnc,
      "G21 G0 X500\nM2\n",
      [for (_ in blueprint.model.joints) 0.0],
      Int64.ofInt(899)) catch (error:Exception) travelError = '$error';
    check(travelError.contains("G-code line 1") && travelError.contains("X travel"),
      'bound CNC travel error names the G-code line and axis: $travelError');
    final result = ToolpathTestSupport.compileCnc(binding,
      cnc,
      "G21 G90 G17\nS12000 M3\nG0 X10 Y10\n" + "F600 G1 X20\nG3 X10 Y20 I-10 J0\nM5\nM2\n",
      [for (_ in blueprint.model.joints) 0.0],
      Int64.ofInt(900));
    check(result.blocks.length > 0, "CNC ProgramCompiler emits execution blocks");
    final last = result.blocks[result.blocks.length - 1].plans;
    check(last.length > 0, "CNC arc is lowered into an execution plan");
    final plan = last[last.length - 1];
    final end = plan.evaluate(plan.durationSeconds).positions;
    near(end[0], 0.01, "CNC arc ends at X", 1e-5);
    near(end[1], 0.02, "CNC arc ends at Y", 1e-5);
    result.dispose();
    cnc.controller.toolLibrary.set(Tool(2, 0.0, 0.002));
    final compensated = ToolpathTestSupport.compileCnc(binding,
      cnc,
      "G21 G90 F600 G41 D2 G1 X10\n" + "G1 X20\nG1 X20 Y10\nG40 G1 X20 Y20\nM2\n",
      [for (_ in blueprint.model.joints) 0.0],
      Int64.ofInt(925));
    check(compensated.blocks.length > 0, "compensated contour lowers through MotionKit");
    compensated.dispose();
    for (arc in ["G17 G2 X5 Y5 Z5 I5 J0", "G18 G3 X5 Y5 Z5 I5 K0", "G19 G2 X5 Y5 Z5 J5 K0"]) {
      final helix = ToolpathTestSupport.compileCnc(binding,
        cnc,
        'G21 G90 F600 $arc\nM2\n',
        [for (_ in blueprint.model.joints) 0.0],
        Int64.ofInt(950));
      final block = helix.blocks[helix.blocks.length - 1];
      final finalPlan = block.plans[block.plans.length - 1];
      final finalPose = binding.solver.forward(finalPlan.evaluate(finalPlan.durationSeconds).positions);
      near(finalPose.x, 0.005, '$arc ends at X', 1e-5);
      near(finalPose.y, 0.005, '$arc ends at Y', 1e-5);
      near(finalPose.z, 0.005, '$arc ends at Z', 1e-5);
      helix.dispose();
    }
  }

  public function testVirtualCncProgram():Void {
    final deterministic = cncTrial(false);
    final repeated = cncTrial(false);
    check(deterministic.length == repeated.length, "CNC simulated run has deterministic sample count");
    for (index in 0...deterministic.length) {
      near(deterministic[index],
        repeated[index],
        'CNC deterministic sample $index',
        1e-9);
    }
    final device = cncTrial(true);
    check(device.length > 0, "CNC program runs through virtual steppers");
    final disconnected = cncTrial(true, true);
    check(disconnected.length > 0, "CNC link-loss trial recorded device positions");
  }

}
