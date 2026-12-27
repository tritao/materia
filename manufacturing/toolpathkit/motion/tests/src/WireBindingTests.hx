import motionkit.axis.MotionAxisBlueprint;
import motionkit.kinematics.WireKinematics;
import motionkit.kinematics.WireSetKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.WireAxisKinematics;
import robotkit.model.Actuator;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import robotkit.profile.RobotProfile;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.motion.HeaterBinding;
import toolpathkit.motion.MachineBinding;
import toolpathkit.motion.ToolpathChannels;
import toolpathkit.motion.ToolpathMotionBinding;
import toolpathkit.motion.WireBinding;
import toolpathkit.motion.WireCompiledClearance;
import toolpathkit.motion.WireKerfForecast;
import toolpathkit.motion.WireMotionKerf;
import toolpathkit.motion.WireProcessError;
import toolpathkit.motion.WireProcessSettings;
import toolpathkit.path.HeatSetpoint;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.setup.WireFrame;
import toolpathkit.setup.WireSet;
import toolpathkit.tool.ToolLibrary;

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

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function wireBlueprint(travelX:Float = 0.6, travelZ:Float = 0.4):MotionSystemBlueprint {
    var model = new RobotModel("wire-bench");
    var base = model.addLink(new Link("base"));
    var specs = [
      {id: "x", lower: -0.05, upper: travelX, axis: [1.0, 0.0, 0.0]},
      {id: "y", lower: -0.05, upper: travelZ, axis: [0.0, 0.0, 1.0]},
      {id: "u", lower: -0.05, upper: travelX, axis: [1.0, 0.0, 0.0]},
      {id: "v", lower: -0.05, upper: travelZ, axis: [0.0, 0.0, 1.0]}
    ];
    var axes:Array<MotionAxisBlueprint> = [];
    for (spec in specs) {
      var link = model.addLink(new Link(spec.id + ".carriage"));
      var joint = model.addJoint(new Joint(spec.id, JointType.Prismatic, base, link, spec.id));
      joint.axis = spec.axis;
      joint.limits = new JointLimits(spec.lower, spec.upper, 0.25, 50.0, 2.0);
      joint.limits.setJerk(20.0, "wire-bench test drive");
      model.addActuator(new Actuator(spec.id + ".motor", 50.0, 0.25,
        Transmission.SimpleTransmission(spec.id, 1.0, 0.0)));
      axes.push(new MotionAxisBlueprint(spec.id, [spec.id], spec.lower, spec.upper, 0.25, 2.0, 0.0));
    }
    var runtime = RobotRuntimeCompiler.compile(model, new RobotProfile(), 1);
    runtime.addTool(new robotkit.tool.HeaterChannels("heater.wire.target", null, 70.0));
    return new MotionSystemBlueprint(model, runtime, axes, 0.01);
  }

  static function wireKinematics(stationA:Float = -0.2, stationB:Float = 0.2,
      springStroke:Float = 0.08):WireKinematics
    return new WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0}, {plane: 0.5, x0: 0.0, z0: 0.0}, stationA, stationB,
      0.99, springStroke, "main-wire");

  static function wireFrame(stationA:Float = -0.2, stationB:Float = 0.2):WireFrame
    return new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), stationA, stationB);

  static function wireMachine(kinematics:motionkit.kinematics.RuledKinematics, wires:Int = 1,
      settlingSeconds:Float = 0.1):MachineBinding {
    var wire = new WireBinding(kinematics);
    wire.setProcess(new WireProcessSettings(0.0004, 0.003, settlingSeconds));
    var machine = MachineBinding.forWire("wire", wire, 0.15, new ToolpathChannels(""));
    machine.heaters.set("wire", new HeaterBinding(10.0, 70.0, 15.0, wires));
    return machine;
  }

  static function lineMove(x0:Float, z0:Float, x1:Float, z1:Float, stationA:Float = -0.2,
      stationB:Float = 0.2):PathGeometry
    return Ruled(Line(p(x0, -z0, stationA), p(x1, -z1, stationA)), Line(p(x0, -z0, stationB), p(x1, -z1, stationB)));

  function rejectCompile(binding:ToolpathMotionBinding, program:ToolpathProgram, initial:Array<Float>,
      code:String):Void {
    var failure:Null<WireProcessError> = null;
    try {
      var compiled = binding.compileDetailed(program, initial, Int64.ofInt(100));
      compiled.compiled.dispose();
    } catch (error:WireProcessError) failure = error;
    check(failure != null, 'Expected compile refusal $code');
    if (failure != null) check(failure.diagnostic.code == code, 'Expected $code, got ${failure.toString()}');
  }

  /** A wire that stops at every facet of a curve melts a full-width pocket there. A corner tolerance keeps it moving. */
  function facetedCurve(blueprint:MotionSystemBlueprint, setup:Setup):Void {
    var facets = 24, start = [0.0, 0.1, 0.0, 0.1], material = HotWireMaterial.eps();
    function height(i:Int):Float return 0.1 + 0.03 * Math.sin(Math.PI * i / facets);
    function cut(tolerance:Float):{widest:Float, steady:Float, seconds:Float, segments:Int} {
      var ops = [
        ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(0)),
        ToolpathOp.Dwell(0.15, Provenance.cam(1))
      ];
      for (i in 0...facets) {
        ops.push(ToolpathOp.Move(MoveKind.Cut,
          lineMove(0.4 * i / facets, height(i), 0.4 * (i + 1) / facets, height(i + 1)), 0.02, tolerance,
          Provenance.cam(2 + i)));
      }
      ops.push(ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(2 + facets)));
      var machine = wireMachine(wireKinematics()), binding = new ToolpathMotionBinding(machine, blueprint);
      var wire = machine.wire;
      if (wire == null) throw "missing wire binding";
      var detailed = binding.compileDetailed(new ToolpathProgram(ops, new ToolLibrary(), [setup]), start,
        Int64.ofInt(300));
      defer detailed.compiled.dispose();
      var widest = 0.0, kerfs:Array<Float> = [];
      for (sample in WireKerfForecast.sample(detailed.compiled, cast(binding.solver, WireAxisKinematics), wire,
        detailed.sourceMap, material, _ -> [25.0], 0.005, 100000, start)) {
        // The wire speeds up from rest and stops outside the stock.
        if (sample.source.line < 7 || sample.source.line > facets - 4) continue;
        kerfs.push(sample.wires[0].span.maxKerf);
        widest = Math.max(widest, sample.wires[0].span.maxKerf);
      }
      std.Comparison.sort(kerfs);
      var seconds = 0.0, segments = 0;
      for (block in detailed.compiled.blocks) {
        for (plan in block.plans) {
          seconds += plan.durationSeconds;
          segments += plan.segments().length;
        }
      }
      return {widest: widest, steady: kerfs[kerfs.length >> 1], seconds: seconds,
        segments: segments};
    }
    var stopping = cut(0.0), moving = cut(0.00005);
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
    var blueprint = wireBlueprint();
    var kinematics = wireKinematics();
    var machine = wireMachine(kinematics);
    var binding = new ToolpathMotionBinding(machine, blueprint);
    var solver = cast(binding.solver, WireAxisKinematics);
    var stock = new SetupStock(0.05, 0.35, -0.2, 0.2, 0.2, 0.0, 0.35,
      [new Fixture("clamp", 0.18, 0.22, -0.02, 0.02, 0.25, 0.30)]);
    var setup = new Setup("cut", p(0, 0, 0), stock, wireFrame());
    var origin = Provenance.cam(1, "slab");

    // 1. Complete heated cut compiles, certifies clearance, forecasts kerf, and executes cleanly.
    var startQ = [0.0, 0.1, 0.0, 0.1];
    var cutProgram = new ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(0)),
      ToolpathOp.Dwell(0.15, Provenance.cam(1)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.4, 0.1), 0.02, 0.0, origin),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(2)),
      ToolpathOp.Dwell(0.0, Provenance.cam(3))
    ], new ToolLibrary(), [setup]);
    var detailed = binding.compileDetailed(cutProgram, startQ, Int64.ofInt(1));
    var wire = machine.wire;
    if (wire == null) throw "missing wire binding";
    var material = HotWireMaterial.eps();
    var observations = WireKerfForecast.sample(detailed.compiled, solver, wire, detailed.sourceMap, material,
      _ -> [25.0], 0.5, 10000, startQ);
    check(observations.length >= 3, 'kerf forecast sampled cutting phase (${observations.length})');
    for (obs in observations) {
      check(obs.wires.length == 1 && obs.wires[0].withinEnvelope, "cut kerf stays within process envelope");
      check(obs.wires[0].span.maxKerf >= 0.0004, "kerf is at least wire diameter");
    }
    var interior = observations[observations.length >> 1];
    check(interior.wires[0].span.maxKerf < 0.001, "interior steady cut kerf is below 1 mm");

    // Direct WireMotionKerf query matches at both explicit material planes and reversed planes.
    var midPlan = detailed.compiled.blocks[1].plans[0];
    var midState = midPlan.evaluate(midPlan.durationSeconds * 0.5);
    var normalKerf = WireMotionKerf.at(midState.positions, midState.velocities, solver, wire, material, [25.0],
      [-0.2, 0.2]);
    var reversedKerf = WireMotionKerf.at(midState.positions, midState.velocities, solver, wire, material, [25.0],
      [0.2, -0.2]);
    near(normalKerf[0].a.kerf, reversedKerf[0].b.kerf, "reversed material planes swap A/B kerf");
    near(normalKerf[0].span.maxKerf, reversedKerf[0].span.maxKerf, "span max kerf is plane-order invariant");

    // Execute compiled cut on SimulationHarness + ManipulatorMotion.
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(blueprint.runtime);
    var robot = new SimulatedRobot("wire", runtime, blueprint.model.name,
      [for (link in blueprint.model.links) link.name], [for (joint in blueprint.model.joints) joint.name]);
    // Pre-position robot to startQ via a cold move or start from [0, 0.1, 0, 0.1] by starting from [0,0,0,0].
    detailed.compiled.dispose();

    var zeroProgram = new ToolpathProgram([
      ToolpathOp.Move(MoveKind.Rapid, lineMove(0.0, 0.0, 0.0, 0.22), 0.0, 0.0, Provenance.cam(10)),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(11)),
      ToolpathOp.Dwell(0.12, Provenance.cam(12)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.22, 0.4, 0.22), 0.04, 0.0, Provenance.cam(13)),
      ToolpathOp.Heat("wire", HeatSetpoint.Power(0.0), false, Provenance.cam(14))
    ], new ToolLibrary(), [setup]);
    var execDetailed = binding.compileDetailed(zeroProgram, [0.0, 0.0, 0.0, 0.0], Int64.ofInt(10));
    var motion = new ManipulatorMotion(robot, binding.compiler, _ -> null, () -> {events: [], overflow: false});
    motion.runCompiled(execDetailed.compiled);
    var ticks = 0;
    while (!motion.completed && motion.failure == null && ticks++ < 3000) {
      motion.update(0.01);
      harness.step(Int64.ofInt(ticks));
    }
    check(motion.completed && motion.failure == null,
      'compiled wire program executes cleanly (${motion.failure}, ticks=$ticks)');
    var finalSnap = robot.snapshot();
    near(finalSnap.positions.get(0), 0.4, "left X reached 0.4 m", 1e-4);
    near(finalSnap.positions.get(1), 0.22, "left Z reached 0.22 m", 1e-4);
    near(finalSnap.positions.get(2), 0.4, "right U reached 0.4 m", 1e-4);
    near(finalSnap.positions.get(3), 0.22, "right V reached 0.22 m", 1e-4);
    harness.dispose();

    // 2. Compiled clearance refusals: unsettled heat entering stock, dwell inside stock, fixture hit, cold segment.
    var slowBinding = new ToolpathMotionBinding(wireMachine(kinematics, 1, 1.0), blueprint);
    var unsettledProgram = new ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(20)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.4, 0.1), 0.2, 0.0, Provenance.cam(21))
    ], new ToolLibrary(), [setup]);
    rejectCompile(slowBinding, unsettledProgram, startQ, "WIRE_HEAT_UNSETTLED");

    var dwellInStock = new ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(30)),
      ToolpathOp.Dwell(0.15, Provenance.cam(31)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.1, 0.2, 0.1), 0.02, 0.0, Provenance.cam(32)),
      ToolpathOp.Dwell(0.2, Provenance.cam(33))
    ], new ToolLibrary(), [setup]);
    rejectCompile(binding, dwellInStock, startQ, "WIRE_DWELL_STOCK");

    var fixtureHit = new ToolpathProgram([
      ToolpathOp.Move(MoveKind.Rapid, lineMove(0.0, 0.27, 0.4, 0.27), 0.0, 0.0, Provenance.cam(40))
    ], new ToolLibrary(), [setup]);
    rejectCompile(binding, fixtureHit, [0.0, 0.27, 0.0, 0.27], "WIRE_FIXTURE");

    // Cold segment clearance check directly on a polynomial.
    var clearCells = WireCompiledClearance.coldSegment([[0.0, 0.4], [0.35], [0.0, 0.4], [0.35]], wire,
      [new Fixture("stock", 0.05, 0.35, -0.2, 0.2, 0.0, 0.2)], 0.001);
    check(clearCells > 0, "cold segment above stock certifies clear");
    var coldRefused = false;
    try WireCompiledClearance.coldSegment([[0.0, 0.4], [0.1], [0.0, 0.4], [0.1]], wire,
      [new Fixture("stock", 0.05, 0.35, -0.2, 0.2, 0.0, 0.2)], 0.001) catch (error:Exception)
      coldRefused = '$error'.contains("WIRE_COLD_CLEARANCE");
    check(coldRefused, "cold segment through stock refuses with WIRE_COLD_CLEARANCE");

    // 3. Multi-wire set binding validates installed wire offsets and forecasts kerf for every wire.
    var wireA = new WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0}, {plane: 0.5, x0: 0.0, z0: 0.0}, -0.2, 0.2, 0.99,
      0.08, "wire-0");
    var wireB = new WireKinematics({plane: -0.5, x0: 0.0, z0: 0.05}, {plane: 0.5, x0: 0.0, z0: 0.05}, -0.2, 0.2, 0.99,
      0.08, "wire-1");
    var setKinematics = new WireSetKinematics([wireA, wireB]);
    var setMachine = wireMachine(setKinematics, 2);
    var setBinding = new ToolpathMotionBinding(setMachine, blueprint);
    var setWire = setMachine.wire;
    if (setWire == null) throw "missing set wire binding";
    var multiSetup = new Setup("multi", p(0, 0, 0), new SetupStock(0.05, 0.35, -0.2, 0.2, 0.2, 0.0, 0.3), wireFrame(),
      new WireSet([p(0, 0, 0), p(0, -0.05, 0)]));
    check(setWire.validateSet(multiSetup) == 2, "multi-wire setup matches installed wire set");
    var multiProgram = new ToolpathProgram([
      ToolpathOp.Heat("wire", HeatSetpoint.Power(25.0), false, Provenance.cam(50)),
      ToolpathOp.Dwell(0.15, Provenance.cam(51)),
      ToolpathOp.Move(MoveKind.Cut, lineMove(0.0, 0.05, 0.4, 0.05), 0.02, 0.0, Provenance.cam(52))
    ], new ToolLibrary(), [multiSetup]);
    var multiDetailed = setBinding.compileDetailed(multiProgram, [0.0, 0.05, 0.0, 0.05], Int64.ofInt(200));
    var multiObs = WireKerfForecast.sample(multiDetailed.compiled,
      cast(setBinding.solver, WireAxisKinematics), setWire,
      multiDetailed.sourceMap, material, _ -> [25.0, 25.0], 0.5, 10000, [0.0, 0.05, 0.0, 0.05]);
    check(multiObs.length >= 3 && multiObs[0].wires.length == 2, "multi-wire kerf forecast reports both wires");
    multiDetailed.compiled.dispose();

    facetedCurve(blueprint, setup);
    println('Wire binding tests passed ($assertions assertions)');
  }
}
