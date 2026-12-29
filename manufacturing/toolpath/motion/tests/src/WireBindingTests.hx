import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.kinematics.WireKinematics;
import materia.motion.kinematics.WireSetKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.WireAxisKinematics;
import materia.robot.model.Actuator;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Vec3;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.motion.HeaterBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.motion.WireCompiledClearance;
import materia.toolpath.motion.WireKerfForecast;
import materia.toolpath.motion.WireMotionKerf;
import materia.toolpath.motion.WireProcessError;
import materia.toolpath.motion.WireProcessSettings;
import materia.toolpath.path.HeatSetpoint;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSet;
import materia.toolpath.tool.ToolLibrary;
import std.Int64;

/** Self-contained 4-axis hot-wire binding, compiled clearance, kerf forecast,
    and simulated execution checks without depending on machinekit examples. */
class WireBindingTests {
  var assertions = 0;

  public function new() {}

  function check(condition:Bool, message:String):Void {
    assertions++;
    if (!condition) throw message;
  }

  function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void
    check(Math.abs(actual - expected) <= tolerance, '$message: expected $expected, got $actual');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function wireBlueprint(travelX:Float = 0.6, travelZ:Float = 0.4):MotionSystemBlueprint {
    final model = RobotModel("wire-bench");
    final base = model.addLink(Link("base"));
    final specs = [
      {id: "x", lower: -0.05, upper: travelX, axis: [1.0, 0.0, 0.0]},
      {id: "y", lower: -0.05, upper: travelZ, axis: [0.0, 0.0, 1.0]},
      {id: "u", lower: -0.05, upper: travelX, axis: [1.0, 0.0, 0.0]},
      {id: "v", lower: -0.05, upper: travelZ, axis: [0.0, 0.0, 1.0]}
    ];
    final axes:Array<MotionAxisBlueprint> = [];
    for (spec in specs) {
      final link = model.addLink(Link(spec.id + ".carriage"));
      final joint = model.addJoint(Joint(spec.id, JointType.Prismatic, base, link, spec.id));
      joint.axis = spec.axis;
      joint.limits = JointLimits(spec.lower, spec.upper, 0.25, 50.0, 2.0);
      joint.limits.setJerk(20.0, "wire-bench test drive");
      model.addActuator(Actuator(spec.id + ".motor", 50.0, 0.25,
        Transmission.SimpleTransmission(spec.id, 1.0, 0.0)));
      axes.push(MotionAxisBlueprint(spec.id, [spec.id], spec.lower, spec.upper, 0.25, 2.0, {homePosition: 0.0}));
    }
    final runtime = RobotRuntimeCompiler.compile(model, RobotProfile(), 1);
    runtime.addTool(materia.robot.tool.HeaterChannels("heater.wire.target", null, 70.0));
    return MotionSystemBlueprint(model, runtime, axes, 0.01);
  }

  static function wireKinematics(stationA:Float = -0.2, stationB:Float = 0.2,
      springStroke:Float = 0.08):WireKinematics
    return WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0}, {plane: 0.5, x0: 0.0, z0: 0.0}, stationA, stationB,
      0.99, springStroke, "main-wire");

  static function wireFrame(stationA:Float = -0.2, stationB:Float = 0.2):WireFrame
    return WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), stationA, stationB);

  static function wireMachine(kinematics:materia.motion.kinematics.RuledKinematics, wires:Int = 1,
      settlingSeconds:Float = 0.1):MachineBinding {
    final wire = WireBinding(kinematics);
    wire.setProcess(WireProcessSettings(0.0004, 0.003, settlingSeconds));
    final machine = MachineBinding.forWire("wire", wire, 0.15, ToolpathChannels(""));
    machine.heaters.set("wire", HeaterBinding(10.0, 70.0, 15.0, wires));
    return machine;
  }

  static function lineMove(x0:Float, z0:Float, x1:Float, z1:Float, stationA:Float = -0.2,
      stationB:Float = 0.2):PathGeometry
    return Ruled(Line(p(x0, -z0, stationA), p(x1, -z1, stationA)), Line(p(x0, -z0, stationB), p(x1, -z1, stationB)));

  function rejectCompile(binding:ToolpathMotionBinding, program:ToolpathProgram, initial:Array<Float>,
      code:String):Void {
    var failure:Null<WireProcessError> = null;
    try {
      final compiled = binding.compileDetailed(program, initial, Int64.ofInt(100));
      compiled.compiled.dispose();
    } catch (error:WireProcessError) failure = error;
    check(failure != null, 'Expected compile refusal $code');
    if (failure != null) check(failure.diagnostic.code == code, 'Expected $code, got ${failure.toString()}');
  }

  /** A wire that stops at every facet of a curve melts a full-width pocket there. A corner tolerance keeps it moving. */
  function facetedCurve(blueprint:MotionSystemBlueprint, setup:Setup):Void {
    final facets = 24;
    final start = [0.0, 0.1, 0.0, 0.1];
    final material = HotWireMaterial.eps();
    function height(i:Int):Float return 0.1 + 0.03 * Math.sin(Math.PI * i / facets);
    function cut(tolerance:Float):{widest:Float, steady:Float, seconds:Float, segments:Int} {
      final ops = [
        ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(0)),
        ToolpathOp.Dwell(0.15, Provenance.cam(1))
      ];
      for (i in 0...facets) {
        ops.push(ToolpathOp.Move(MoveKind.Cut,
          lineMove(0.4 * i / facets, height(i), 0.4 * (i + 1) / facets, height(i + 1)), 0.02, tolerance,
          Provenance.cam(2 + i)));
      }
      ops.push(ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(2 + facets)));
      final machine = wireMachine(wireKinematics());
      final binding = ToolpathMotionBinding(machine, blueprint);
      final wire = machine.wire;
      if (wire == null) throw "missing wire binding";
      final detailed = binding.compileDetailed(ToolpathProgram(ops, ToolLibrary(), [setup]), start,
        Int64.ofInt(300));
      defer detailed.compiled.dispose();
      var widest = 0.0;
      final kerfs:Array<Float> = [];
      for (sample in WireKerfForecast.sample(detailed.compiled, cast(binding.solver, WireAxisKinematics), wire,
        detailed.sourceMap, material, _ -> [25.0], {
          stepSeconds: 0.005,
          maxSamples: 100000,
          initialJoints: start
        })) {
        // The wire speeds up from rest and stops outside the stock.
        if (sample.source.line < 7 || sample.source.line > facets - 4) continue;
        kerfs.push(sample.wires[0].span.maxKerf);
        widest = Math.max(widest, sample.wires[0].span.maxKerf);
      }
      std.Comparison.sort(kerfs);
      var seconds = 0.0;
      var segments = 0;
      for (block in detailed.compiled.blocks) {
        for (plan in block.plans) {
          seconds += plan.durationSeconds;
          segments += plan.segments().length;
        }
      }
      return {widest: widest, steady: kerfs[kerfs.length >> 1], seconds: seconds,
        segments: segments};
    }
    final stopping = cut(0.0);
    final moving = cut(0.00005);
    near(stopping.widest, material.maxKerf, "a stopped wire melts the material's largest kerf", 1e-9);
    check(moving.widest < moving.steady * 1.05,
      'a rounded facet keeps its kerf: ${moving.widest} m against ${moving.steady} m');
    near(moving.steady, stopping.steady, "rounding does not change the steady kerf", 1e-5);
    check(moving.seconds < stopping.seconds, "a wire that does not stop is no slower");
    check(moving.segments * blueprint.ownerPeriodSeconds() < 2 * moving.seconds,
      'rounded corners stay within the robot link: ${moving.segments} segments in ${moving.seconds} s');
  }

  public function run():Void {
    assertions = 0;
    final blueprint = wireBlueprint();
    final kinematics = wireKinematics();
    final machine = wireMachine(kinematics);
    final binding = ToolpathMotionBinding(machine, blueprint);
    final solver = cast(binding.solver, WireAxisKinematics);
    final stock = SetupStock({
      minX: 0.05,
      maxX: 0.35,
      minY: -0.2,
      maxY: 0.2,
      top: 0.2,
      bottom: 0.0,
      safeZ: 0.35,
      fixtures: [Fixture("clamp", 0.18, 0.22, -0.02, 0.02, 0.25, 0.30)]
    });
    final setup = Setup("cut", p(0, 0, 0), stock, wireFrame());
    final origin = Provenance.cam(1, "slab");

    // 1. Complete heated cut compiles, certifies clearance, forecasts kerf, and executes cleanly.
    final startQ = [0.0, 0.1, 0.0, 0.1];
    final cutProgram = ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(0)),
      ToolpathOp.Dwell(0.15, Provenance.cam(1)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.4, 0.1), 0.02, 0.0, origin),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(2)),
      ToolpathOp.Dwell(0.0, Provenance.cam(3))
    ], ToolLibrary(), [setup]);
    final detailed = binding.compileDetailed(cutProgram, startQ, Int64.ofInt(1));
    final wire = machine.wire;
    if (wire == null) throw "missing wire binding";
    final material = HotWireMaterial.eps();
    final observations = WireKerfForecast.sample(detailed.compiled, solver, wire, detailed.sourceMap, material,
      _ -> [25.0], {
        stepSeconds: 0.5,
        maxSamples: 10000,
        initialJoints: startQ
      });
    check(observations.length >= 3, 'kerf forecast sampled cutting phase (${observations.length})');
    for (obs in observations) {
      check(obs.wires.length == 1 && obs.wires[0].withinEnvelope, "cut kerf stays within process envelope");
      check(obs.wires[0].span.maxKerf >= 0.0004, "kerf is at least wire diameter");
    }
    final interior = observations[observations.length >> 1];
    check(interior.wires[0].span.maxKerf < 0.001, "interior steady cut kerf is below 1 mm");

    // Direct WireMotionKerf query matches at both explicit material planes and reversed planes.
    final midPlan = detailed.compiled.blocks[1].plans[0];
    final midState = midPlan.evaluate(midPlan.durationSeconds * 0.5);
    final normalKerf = WireMotionKerf.at(midState.positions, midState.velocities, solver, wire, material, [25.0],
      [-0.2, 0.2]);
    final reversedKerf = WireMotionKerf.at(midState.positions, midState.velocities, solver, wire, material, [25.0],
      [0.2, -0.2]);
    near(normalKerf[0].a.kerf, reversedKerf[0].b.kerf, "reversed material planes swap A/B kerf");
    near(normalKerf[0].span.maxKerf, reversedKerf[0].span.maxKerf, "span max kerf is plane-order invariant");

    // Execute compiled cut on SimulationHarness + ManipulatorMotion.
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("wire", runtime, blueprint.model.name,
      [for (link in blueprint.model.links) link.name], [for (joint in blueprint.model.joints) joint.name]);
    // Pre-position robot to startQ via a cold move or start from [0, 0.1, 0, 0.1] by starting from [0,0,0,0].
    detailed.compiled.dispose();

    final zeroProgram = ToolpathProgram([
      ToolpathOp.Move(MoveKind.Rapid, lineMove(0.0, 0.0, 0.0, 0.22), 0.0, 0.0, Provenance.cam(10)),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(11)),
      ToolpathOp.Dwell(0.12, Provenance.cam(12)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.22, 0.4, 0.22), 0.04, 0.0, Provenance.cam(13)),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(14))
    ], ToolLibrary(), [setup]);
    final execDetailed = binding.compileDetailed(zeroProgram, [0.0, 0.0, 0.0, 0.0], Int64.ofInt(10));
    final motion = ManipulatorMotion(robot, binding.compiler, _ -> null, () -> {events: [], overflow: false});
    motion.runCompiled(execDetailed.compiled);
    var ticks = 0;
    while (!motion.completed && motion.failure == null && ticks++ < 3000) {
      motion.update(0.01);
      harness.step(Int64.ofInt(ticks));
    }
    check(motion.completed && motion.failure == null,
      'compiled wire program executes cleanly (${motion.failure}, ticks=$ticks)');
    final finalSnap = robot.snapshot();
    near(finalSnap.positions.get(0), 0.4, "left X reached 0.4 m", 1e-4);
    near(finalSnap.positions.get(1), 0.22, "left Z reached 0.22 m", 1e-4);
    near(finalSnap.positions.get(2), 0.4, "right U reached 0.4 m", 1e-4);
    near(finalSnap.positions.get(3), 0.22, "right V reached 0.22 m", 1e-4);
    harness.dispose();

    // 2. Compiled clearance refusals: unsettled heat entering stock, dwell inside stock, fixture hit, cold segment.
    final slowBinding = ToolpathMotionBinding(wireMachine(kinematics, 1, 1.0), blueprint);
    final unsettledProgram = ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(20)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.4, 0.1), 0.2, 0.0, Provenance.cam(21))
    ], ToolLibrary(), [setup]);
    rejectCompile(slowBinding, unsettledProgram, startQ, "WIRE_HEAT_UNSETTLED");

    final dwellInStock = ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(30)),
      ToolpathOp.Dwell(0.15, Provenance.cam(31)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.2, 0.1), 0.02, 0.0, Provenance.cam(32)),
      ToolpathOp.Dwell(0.2, Provenance.cam(33))
    ], ToolLibrary(), [setup]);
    rejectCompile(binding, dwellInStock, startQ, "WIRE_DWELL_STOCK");

    final fixtureHit = ToolpathProgram([
      ToolpathOp.Move(MoveKind.Rapid, lineMove(0.0, 0.27, 0.4, 0.27), 0.0, 0.0, Provenance.cam(40))
    ], ToolLibrary(), [setup]);
    rejectCompile(binding, fixtureHit, [0.0, 0.27, 0.0, 0.27], "WIRE_FIXTURE");

    // Cold segment clearance check directly on a polynomial.
    final clearCells = WireCompiledClearance.coldSegment([[0.0, 0.4], [0.35], [0.0, 0.4], [0.35]], wire,
      [Fixture("stock", 0.05, 0.35, -0.2, 0.2, 0.0, 0.2)], 0.001);
    check(clearCells > 0, "cold segment above stock certifies clear");
    var coldRefused = false;
    try WireCompiledClearance.coldSegment([[0.0, 0.4], [0.1], [0.0, 0.4], [0.1]], wire,
      [Fixture("stock", 0.05, 0.35, -0.2, 0.2, 0.0, 0.2)], 0.001) catch (error:Exception)
      coldRefused = '$error'.contains("WIRE_COLD_CLEARANCE");
    check(coldRefused, "cold segment through stock refuses with WIRE_COLD_CLEARANCE");

    // 3. Multi-wire set binding validates installed wire offsets and forecasts kerf for every wire.
    final wireA = WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0}, {plane: 0.5, x0: 0.0, z0: 0.0}, -0.2, 0.2, 0.99,
      0.08, "wire-0");
    final wireB = WireKinematics({plane: -0.5, x0: 0.0, z0: 0.05}, {plane: 0.5, x0: 0.0, z0: 0.05}, -0.2, 0.2, 0.99,
      0.08, "wire-1");
    final setKinematics = WireSetKinematics([wireA, wireB]);
    final setMachine = wireMachine(setKinematics, 2);
    final setBinding = ToolpathMotionBinding(setMachine, blueprint);
    final setWire = setMachine.wire;
    if (setWire == null) throw "missing set wire binding";
    final multiSetup = Setup("multi", p(0, 0, 0), SetupStock({
      minX: 0.05,
      maxX: 0.35,
      minY: -0.2,
      maxY: 0.2,
      top: 0.2,
      bottom: 0.0,
      safeZ: 0.3
    }), wireFrame(), WireSet([
      p(0, 0, 0),
      p(0, -0.05, 0)
    ]));
    check(setWire.validateSet(multiSetup) == 2, "multi-wire setup matches installed wire set");
    final multiProgram = ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(50)),
      ToolpathOp.Dwell(0.15, Provenance.cam(51)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.05, 0.4, 0.05), 0.02, 0.0, Provenance.cam(52))
    ], ToolLibrary(), [multiSetup]);
    final multiDetailed = setBinding.compileDetailed(multiProgram, [0.0, 0.05, 0.0, 0.05], Int64.ofInt(200));
    final multiObs = WireKerfForecast.sample(multiDetailed.compiled,
      cast(setBinding.solver, WireAxisKinematics), setWire,
      multiDetailed.sourceMap, material, _ -> [25.0, 25.0], {
        stepSeconds: 0.5,
        maxSamples: 10000,
        initialJoints: [0.0, 0.05, 0.0, 0.05]
      });
    check(multiObs.length >= 3 && multiObs[0].wires.length == 2, "multi-wire kerf forecast reports both wires");
    multiDetailed.compiled.dispose();

    facetedCurve(blueprint, setup);
    println('Wire binding tests passed ($assertions assertions)');
  }
}
