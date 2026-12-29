import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.MotionOptions;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.PlanDiagnostic;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.project.SceneArtifact;
import materia.robot.model.Joint;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import std.Int64;

/** The two axes of a Cartesian machine as a two-joint chain: the pose is where the joints are. */
class CartesianSolver implements KinematicsSolver {
  public function new() {}
  public function affineMap():Null<AffineJointMap> return null;
  public function fork():KinematicsSolver return this;
  public function jointCount():Int return 2;
  public function forward(q:Array<Float>):Transform3 return Transform3(q[0], q[1]);
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> return [
        target.x,
        target.y
      ];
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> return [[
        target.x,
        target.y
      ]];
  public function solvePath(request:materia.motion
    .kinematics.PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?preferredRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return [
        twist.linearX,
        twist.linearY
      ];
}

/**
 * The CoreXY plotter example run through MotionKit: a program of moves along X and Y is planned for the two axes
 * alone, and the runtime turns the belts' pulleys, each motor with both axes, on the deterministic backend.
 */
class CoreXyTests extends MotionKitTestSupport {
  static function slot(index:Map<String, Int>, id:String):Int {
    final found = index.get(id);
    if (found == null) throw 'the plotter has no joint "$id"';
    return found;
  }

  public function testBeltDisplay():Void {
    final belt = materia.machine.motion.transmission.TimingBelt
      .twoPulley(materia.machine.motion.transmission.TimingBeltProfile.GT2,
      20,
      20,
      100,
      6);
    final a = materia.machine.motion.transmission.TimingBeltMesh.build(belt, 0.0);
    final b = materia.machine.motion.transmission.TimingBeltMesh.build(belt, belt.pitch * 0.25);
    check(a.positions.length > 1000 && a.indices.length > 1000, "the display belt has a tooth mesh");
    var different = a.positions.length != b.positions.length;
    for (i in 0...Math.min(a.positions.length,
      b.positions.length).toInt()) {
      if (Math.abs(a.positions[i] - b.positions[i]) > 1e-8) different = true;
    }
    check(different, "the driving pulley's material phase moves the tooth mesh");
    final cycle = materia.machine.motion.transmission.TimingBeltMesh.build(belt, belt.pitch);
    check(cycle.positions.length == a.positions.length, "one tooth pitch preserves mesh topology");
    for (i in 0...a.positions.length) {
      near(cycle.positions[i],
        a.positions[i],
        "one tooth pitch repeats the tooth profile",
        1e-7);
    }
    for (value in a.normals) check(Math.isFinite(value), "belt display normals remain finite");
    final scene = SceneArtifact.decode(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final machine = scene.machineMotion;
    if (machine == null) throw "CoreXY preview scene lost its machineMotion";
    check(machine.belts.length == 2 && machine.belts[0].driverJoint == "pulleyA-turn",
      "the artifact retains the physical wrap attachments and driving joint of both belts");
    check(machine.program != null && machine.program.axes.join(",") == "x,y",
      "the plotter ships its independent-axis program");
    final beltParts = [for (part in scene.parts) if (part.id == "beltA" || part.id == "beltB") part];
    check(beltParts.length == 2 && beltParts[0].vertexCount > 1000, "the static preview draws belt teeth too");
    final firstBelt = machine.belts[0];
    final firstWrap = firstBelt.wraps[0];
    final badMachine:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: [
        {
          occurrence: firstBelt.occurrence,
          pitch: firstBelt.pitch,
          width: firstBelt.width,
          thickness: firstBelt.thickness,
          driverJoint: firstBelt.driverJoint,
          driverWrap: firstBelt.driverWrap,
          driverSign: firstBelt.driverSign,
          wraps: [
            {
              occurrence: firstWrap.occurrence,
              connector: "missing-connector",
              radius: firstWrap.radius,
              side: firstWrap.side
            }
          ].concat(firstBelt.wraps.slice(1))
        }
      ].concat(machine.belts.slice(1)),
      program: machine.program,
      virtualDevice: machine.virtualDevice,
      contacts: machine.contacts,
      digitalProgram: machine.digitalProgram,
      pressBrake: machine.pressBrake,
      hobbing: machine.hobbing,
      enclosureGuard: machine.enclosureGuard,
      cableChains: machine.cableChains,
      printedPatterns: machine.printedPatterns
    };
    throws(() -> SceneArtifact.encode({
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: badMachine,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    }), "moving belts reject a missing physical connector");
  }

  public function testMotorSpaceTiming():Void {
    final motors = materia.motion.robot.MotorSpaceConstraints([[1.0, 1.0], [1.0, -1.0]], [1.0, 1.0]);
    function move(goal:Array<Float>):Trajectory return motors.move([0.0, 0.0],
      goal,
      [1.0, 1.0],
      [100.0, 100.0],
      [10000.0, 10000.0]);
    final single = move([1.0, 0.0]);
    final diagonal = move([1.0, 1.0]);
    final opposite = move([1.0, -1.0]);
    motors.validate(single);
    motors.validate(diagonal);
    motors.validate(opposite);
    check(single.durationSeconds() < diagonal.durationSeconds() * 0.6,
      "a single-axis move uses both motors' full speed rather than their diagonal box");
    near(diagonal.durationSeconds(),
      opposite.durationSeconds(),
      "both diagonals obey the motor that carries their sum",
      1e-8);
    final peak = single.evaluate(single.durationSeconds() / 2.0).velocities[0];
    near(peak, 1.0, "single-axis cruise reaches the full motor speed", 1e-8);
    near(diagonal.evaluate(diagonal.durationSeconds() / 2.0).velocities[0],
      0.5,
      "diagonal cruise divides the moving motor's speed between the two axes",
      1e-8);
    function time(goal:Array<Float>):materia.motion.planner.TimedPath {
      final zero = [0.0, 0.0];
      final path = materia.motion.planner.JointPathSamples([0.0, 1.0], [zero, goal], [goal, goal], [zero, zero]);
      return motors.time(materia.motion.planner.ToppraPathTiming(),
        path,
        materia.motion.planner.PathTimingLimits([1.0, 1.0], [100.0, 100.0]));
    }
    final timedSingle = time([1.0, 0.0]);
    final timedDiagonal = time([1.0, 1.0]);
    motors.validate(timedSingle.trajectory);
    motors.validate(timedDiagonal.trajectory);
    check(timedSingle.trajectory.jointCount() == 2, "motor timing returns only the authored axes");
    check(timedSingle.trajectory.durationSeconds() < timedDiagonal.trajectory.durationSeconds() * 0.6,
      "Cartesian path timing also uses direction-dependent motor speed limits");
    near(timedSingle.distanceToTime(1.0),
      timedSingle.trajectory.durationSeconds(),
      "motor timing preserves its distance map",
      1e-8);
    final tooFast = Trajectory.fromPositionSamples([0.0, 1.0], [[0.0, 0.0], [1.0, 1.0]]);
    var rejected = false;
    try motors.validate(tooFast) catch (_:Exception) rejected = true;
    check(rejected, "a lowered path exceeding a motor's sum is rejected");
    for (trajectory in [single,
      diagonal, opposite, tooFast, timedSingle.trajectory, timedDiagonal.trajectory]) {
      trajectory.dispose();
    }
    timedSingle.releaseDistanceMap();
    timedDiagonal.releaseDistanceMap();

    final driveLimited = materia.motion.robot.MotorSpaceConstraints([[1.0, 1.0], [1.0, -1.0]],
      [5.0, 5.0],
      null,
      [1.0, 1.0],
      [2.0, 2.0],
      ["OM-R1 fixture motor A", "OM-R1 fixture motor B"]);
    final smooth = driveLimited.move([0.0, 0.0], [0.1, 0.1], [10.0, 10.0], [100.0, 100.0], [10000.0, 10000.0]);
    driveLimited.validate(smooth);
    check(smooth.durationSeconds() > 1.0, "a diagonal rapid obeys the shared motor's jerk rather than axis jerk alone");
    final middle = smooth.evaluate(smooth.durationSeconds() / 2.0).positions;
    near(middle[0], middle[1], "motor-limited rapids retain their admitted straight geometry");
    smooth.dispose();
    for (coefficients in [[[0.0,
      0.0, 1.0], [0.0, 0.0, 1.0]], [[0.0, 0.0, 0.0, 1.0 / 3.0], [0.0, 0.0, 0.0, 1.0 / 3.0]]]) {
      final excessive = Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Int64.ofInt(100000000),
        coefficients: coefficients
      }]);
      var refused = false;
      try driveLimited.validate(excessive) catch (_:Exception) refused = true;
      check(refused, "motor-space certification rejects an isolated acceleration or jerk excess below its speed cap");
      excessive.dispose();
    }
    final model = RobotModel("jerk-row-fixture");
    final base = model.addLink(Link("base"));
    for (id in ["x", "y", "motor"]) {
      final body = model.addLink(Link(id));
      final joint = model.addJoint(Joint(id,
        id == "motor" ? materia.robot.model.JointType.Continuous : materia.robot.model.JointType.Prismatic,
        base,
        body));
      joint.limits = materia.robot.model.JointLimits(-1, 1, 5, null, 1);
      if (id == "motor") joint.limits.setJerk(2, "OM-R1 explicit shared motor assumption");
    }
    model.addCoupling(materia.robot.model.JointCoupling("xm", "x", "motor", 1, 0));
    model.addCoupling(materia.robot.model.JointCoupling("ym", "y", "motor", 1, 0));
    final derived = materia.motion.robot.MotorSpaceConstraints.of(model, ["x", "y"]);
    check(derived.rows.length == 1 && derived.jerks[0] == 2 && derived.jerkProvenance[0].contains("shared motor"),
      "shared motor rows carry their stated jerk and provenance without summing axis jerk caps");
    var missing = false;
    final zero = [0.0, 0.0];
    final goal = [0.1, 0.1];
    final path = materia.motion.planner.JointPathSamples([0.0, 1.0], [zero, goal], [goal, goal], [zero, zero]);
    try motors.time(materia.motion.planner.ToppraPathTiming(),
      path,
      materia.motion.planner.PathTimingLimits([1.0, 1.0],
      [2.0, 2.0],
      null,
      {maxJerk: [3.0, 3.0], jerkProvenance: ["fixture x", "fixture y"]})) catch (_:Exception) missing = true;
    check(missing, "a jerk-timed augmented path rejects an unstated shared-drive jerk");
    final affine = materia.motion.planner.AffinePathTiming(1e-9);
    final jerkTimed = driveLimited.time(affine,
      path,
      materia.motion.planner.PathTimingLimits([1.0, 1.0],
      [2.0, 2.0],
      null,
      {maxJerk: [3.0, 3.0], jerkProvenance: ["fixture x", "fixture y"]}));
    driveLimited.validate(jerkTimed.trajectory);
    check(jerkTimed.bindingConstraints.any(binding -> binding.kind
      == materia.motion.planner.BindingConstraint.BindingConstraintKind.JointJerk),
      "affine timing reports its binding drive jerk through the shared time-law owner");
    near(jerkTimed.distanceToTime(1.0),
      jerkTimed.trajectory.durationSeconds(),
      "affine timing retains the same distance-to-clock contract",
      1e-9);
    check(jerkTimed.trajectory.jointCount() == 2, "affine motor timing selects only physical output axes");
    jerkTimed.releaseDistanceMap();
    jerkTimed.trajectory.dispose();
  }

  public function testTwoBeltCompliance():Void {
    final model = RobotModel("two-belts");
    final base = model.addLink(Link("base"));
    for (id in ["x", "y", "a", "b"]) {
      final body = model.addLink(Link(id + ".body"));
      model.addJoint(Joint(id,
        id == "x" || id == "y" ? materia.robot.model.JointType.Prismatic : materia.robot.model.JointType.Continuous,
        base,
        body));
    }
    function axisStiffness():Float {
      final load = materia.robot.model.DriveLoads.forAxis(model, "x");
      if (load == null) throw "The belt model lost its X drive";
      return load.stiffness;
    }
    final a = materia.robot.model.JointCoupling("xa", "x", "a", 1, 0);
    final b = materia.robot.model.JointCoupling("xb", "x", "b", 1, 0);
    a.stiffness = 1000;
    b.stiffness = 3000;
    model.addCoupling(a);
    model.addCoupling(b);
    model.addActuator(materia.robot.model.Actuator("a.motor",
      1,
      1,
      materia.robot.model.Transmission.SimpleTransmission("a", 1, 0)));
    model.addActuator(materia.robot.model.Actuator("b.motor",
      1,
      1,
      materia.robot.model.Transmission.SimpleTransmission("b", 1, 0)));
    near(axisStiffness(), 4000, "independent parallel belts add stiffness", 1e-9);
    model.addCoupling(materia.robot.model.JointCoupling("ya", "y", "a", 1, 0));
    model.addCoupling(materia.robot.model.JointCoupling("yb", "y", "b", -1, 0));
    near(axisStiffness(), 3000, "unequal CoreXY belts combine through the full stiffness matrix", 1e-9);
    final shared = materia.robot.model.DriveLoads.of(model);
    final elastic = shared[0].elastic;
    if (elastic == null) throw "CoreXY shared drive has no elastic matrix";
    final displaced = elastic.deflections([1.0, 0.0]);
    near(displaced[0], 1.0 / 3000, "unequal belts deflect under X load", 1e-9);
    near(displaced[1], 1.0 / 6000, "unequal belts produce the derived cross-axis deflection", 1e-9);
    a.backlash = 0.002;
    b.backlash = 0.004;
    final lost = materia.robot.model.DriveLoads.forAxis(model, "x");
    if (lost == null) throw "The shared drive lost its X axis";
    near(lost.backlash, 0.003, "independent motor lost motion has its worst Jacobian projection", 1e-9);
    a.stiffness = 0;
    near(axisStiffness(), 12000, "a rigid CoreXY belt leaves the other belt compliant", 1e-9);
    b.stiffness = 0;
    near(axisStiffness(), 0, "two rigid paths have no deflection", 1e-9);
  }

  public function testPlotterDrawsASquare():Void {
    plotterTrial(false);
    plotterTrial(true);
  }

  public function testCompiledExactStopClock():Void plotterTrial(true, true);

  function plotterTrial(virtual:Bool, fixedClock:Bool = false):Void {
    final scene = SceneArtifact.decode(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "CoreXY plotter scene has no assembly definition";
    var model = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    final steady = PlanCheckOptions().steady;
    var device:Null<materia.robot.runtime.VirtualDeviceOptions> = null;
    if (virtual) {
      final binding = materia.robot.device.DeviceBinding.bind(model,
        materia.robot.device.DeviceLayout.forActuators(model),
        40000);
      model = binding.model;
      device = materia.robot.runtime.VirtualDeviceOptions();
      device.actuators = binding.virtualActuators();
    }
    model.materializeLimits(true);
    final runtimeBlueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile(), 1);
    final index = Map<String, Int>();
    for (joint in 0...model.joints.length) index.set(model.joints[joint].id, joint);
    final radius = 1e-3 * materia.machine.testing.CoreXyPlotterFixture.TEETH * 2.0 / (2.0 * Math.PI);

    // The axes' limits come from both motors, and are the planner's.
    final planning = RobotModel("plotter.axes");
    var parent = planning.addLink(Link("plotter.base"));
    final driven:Array<Int> = [];
    for (id in ["x", "y"]) {
      final child = planning.addLink(Link(id + ".carriage"));
      final source = model.joints[slot(index, id)];
      final joint = planning.addJoint(Joint(id, source.type, parent, child, source.id));
      joint.axis = source.axis.copy();
      joint.limits = model.coupledLimits(id, steady, true);
      driven.push(slot(index, id));
      parent = child;
    }
    final velocities = [for (joint in planning.joints) joint.limits.requireVelocity()];
    final accelerations = [for (joint in planning.joints) joint.limits.requireAcceleration()];
    check(velocities[0] > 0.0 && accelerations[0] > 0.0 && accelerations[1] > 0.0,
      "the axes have limits from their motors");
    near(velocities[1], velocities[0], "X and Y are as fast as each other", 1e-12);
    check(accelerations[1] < accelerations[0], "Y accelerates less, carrying the gantry as well as the carriage");
    println('corexy axis limits: ${Math.fround(velocities[0] * 1e4) / 10} mm/s, ${accelerations[0].roundTo(3)} and ${accelerations[1].roundTo(3)} m/s²');

    final limits = ValidationLimits(2,
      Int64.ofInt(runtimeBlueprint.revision),
      Int64.ofInt(runtimeBlueprint.calibrationRevision));
    for (joint in 0...2) {
      limits.position(joint, -0.05, 0.05);
      limits.velocity(joint, velocities[joint] * 0.95);
      limits.acceleration(joint, accelerations[joint] * 0.95);
      limits.jerk(joint, accelerations[joint] * 40.0);
    }
    final ids = ["x", "y"];
    final compiler = ProgramCompiler(CartesianSolver(),
      limits,
      "work",
      {
        maxVelocity: [for (limit in velocities) limit * 0.95],
        maxAcceleration: [for (limit in accelerations) limit * 0.95],
        maxJerk: [for (joint in 0...2) Math.min(accelerations[joint] * 20.0,
          planning.joints[joint].limits.requireJerk() * 0.95)],
        jerkProvenance: [for (_ in accelerations) "CoreXyTests explicit scenario jerk input, within the plotter's own"],
        startTolerances: StartTolerances.uniform(2, virtual ? 2.5e-5 : 1e-5, 0.02, 0.02)
      });
    final options = PlanCheckOptions();
    options.steady = steady;
    compiler.planCheck = PlanCheck(model, ids, options);
    compiler.motorSpace = materia.motion.robot.MotorSpaceConstraints.of(model, ids, 0.95);
    // A 30 mm square, then its diagonal both ways.
    var corners = [[0.03, 0.0], [0.03, 0.03], [0.0, 0.03], [0.0, 0.0], [0.03, 0.03], [0.0, 0.0]];
    if (fixedClock) {
      final repeated:Array<Array<Float>> = [];
      for (_ in 0...5) {
        for (corner in corners) repeated.push(corner.copy());
      }
      corners = repeated;
    }
    final program = MotionProgram([for (corner in corners) MotionOp.MoveJ(MoveTarget.JointTarget(corner),
      MotionOptions(),
      Blend.ExactStop)]);
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(runtimeBlueprint, null, device);
    if (virtual) {
      for (tick in 0...100) harness.step(Int64.ofInt(tick));
    }
    final robot = SimulatedRobot("plotter",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      function() return {events: [], overflow: false},
      driven,
      virtual ? {completionPositionTolerance: [2.5e-5, 2.5e-5]} : null);
    var plannedSeconds = 0.0;
    if (fixedClock) {
      final compiled = compiler.compile(program, [0.0, 0.0], motion.compilationPlanId());
      for (block in compiled.blocks) {
        for (plan in block.plans) plannedSeconds += plan.durationSeconds;
      }
      motion.runCompiled(compiled);
    } else {
      motion.run(program);
    }
    var tick = 0;
    var guard = 0;
    var clockStartedAt = Math.NaN;
    var peak = 0.0;
    var worstSum = 0.0;
    var worstDiagonal = 0.0;
    var alike = 0;
    var opposite = 0;
    final motorSpeed = [0.0, 0.0];
    var previous = [0.0, 0.0, 0.0, 0.0];
    while (!motion.completed && motion.failure == null && guard++ < 6000) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      final snapshot = robot.snapshot();
      // Establish the one initial transport epoch from owner telemetry. Later
      // queue-drain delays remain in the elapsed time and must fail this test.
      if (fixedClock && !Math.isFinite(clockStartedAt) && Int64.compare(snapshot.trajectoryTimeNs, Int64.ofInt(0)) > 0)
        clockStartedAt = tick * 0.01 - Int64.toFloat(snapshot.trajectoryTimeNs) * 1e-9;
      final x = snapshot.positions.get(slot(index, "x"));
      final y = snapshot.positions.get(slot(index, "y"));
      // Every pulley is where its belts put it: the sum of its couplings' terms.
      for (follower in model.joints) {
        var wanted = 0.0;
        var any = false;
        for (coupling in model.couplings) {
          if (coupling.follower == follower.id) {
            any = true;
            wanted += coupling.ratio * snapshot.positions.get(slot(index, coupling.leader)) + coupling.offset;
          }
        }
        if (any) worstSum = Math.max(worstSum, Math.abs(snapshot.positions.get(slot(index, follower.id)) - wanted));
      }
      final a = snapshot.positions.get(slot(index, "pulleyA-turn"));
      final b = snapshot.positions.get(slot(index,
        "pulleyB-turn"));
      peak = Math.max(peak, Math.max(Math.abs(a), Math.abs(b)));
      // The motors are (x - y) / R and (x + y) / R, whatever the plan's timing.
      worstDiagonal = Math.max(worstDiagonal, Math.max(Math.abs(a - (x - y) / radius), Math.abs(b - (x + y) / radius)));
      final da = a - previous[0];
      final db = b - previous[1];
      final dx = x - previous[2];
      final dy = y - previous[3];
      motorSpeed[0] = Math.max(motorSpeed[0], Math.abs(da) / 0.01);
      motorSpeed[1] = Math.max(motorSpeed[1], Math.abs(db) / 0.01);
      if (Math.abs(dy) < (virtual ? 2.5e-5 : 1e-9)
        && Math.abs(dx) > 1e-5 && Math.abs(da - db) < (virtual ? 0.004 : 1e-6)) {
        alike++;
      }
      if (Math.abs(dx) < (virtual ? 2.5e-5 : 1e-9)
        && Math.abs(dy) > 1e-5 && Math.abs(da + db) < (virtual ? 0.004 : 1e-6)) {
        opposite++;
      }
      previous = [a, b, x, y];
    }
    final finished = robot.snapshot();
    final endX = finished.positions.get(slot(index, "x"));
    final endY = finished.positions.get(slot(index, "y"));
    check(motion.completed,
      'the program completes (${motion.failure}, safety=${finished.safety}, active=${finished.trajectoryActive}, queue=${finished.trajectoryQueueDepth}, end=$endX,$endY, tick=$tick)');
    if (fixedClock) {
      final elapsed = tick * 0.01 - clockStartedAt;
      println('Compiled exact-stop clock: $elapsed executed, $plannedSeconds planned, ${corners.length} moves; startup=$clockStartedAt, submission-to-completion=${tick * 0.01}');
      check(Math.abs(elapsed - plannedSeconds) / plannedSeconds <= 0.01,
        'compiled device plans retain their fixed clock within 1%: $elapsed vs $plannedSeconds');
    }
    check([for (finding in motion.checks.diagnostics) if (finding.kind
      != materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.Accuracy) finding].length == 0,
      'a program at 95% of the axes\' limits asks no motor for more than it gives: ${[for (d in motion.checks.diagnostics) d.toString()]}');
    near(endX, 0.0, "the square ends where it began, x", virtual ? 2.5e-5 : 1e-6);
    near(endY, 0.0, "the square ends where it began, y", virtual ? 2.5e-5 : 1e-6);
    check(worstSum < 1e-9, 'every pulley is the sum of its couplings\' terms all along: $worstSum');
    check(worstDiagonal < 1e-9, 'and the motors are (x - y) / R and (x + y) / R: $worstDiagonal');
    // Single-clock exact-stop streaming passes through the far corner between
    // 10 ms simulation ticks instead of dwelling for an idle tick at each vertex.
    near(peak,
      0.06 / radius,
      "the motors turn furthest at the far corner, both axes at 30 mm: 60 mm of belt",
      virtual ? 0.004 : 0.001);
    check(alike > 10 && opposite > 10,
      'x alone turns both motors alike ($alike ticks) and y alone against each other ($opposite)');
    // The axes' speed limit is the motors': both turning at their top speed along an axis.
    check(motorSpeed[0] < 204.0 && motorSpeed[1] < 204.0, 'motors stay under their 204 rad/s: ${motorSpeed}');
    println('corexy square: ${tick} ticks, motors at most ${motorSpeed[0].roundTo(1)} and ${motorSpeed[1].roundTo(1)} rad/s');
    harness.dispose();
  }

  /** A plan for the two axes from `from` to `to` within `scale` times their limits. */
  function plan(model:RobotModel,
      from:Array<Float>,
      to:Array<Float>,
      scale:Float,
      steady:SteadyLoads,
      coordinated:Bool = false):ExecutionPlan {
    final velocities = [for (id in ["x", "y"]) scale * model.coupledLimits(id, steady).requireVelocity()];
    final accelerations = [for (id in ["x", "y"]) scale * model.coupledLimits(id, steady).requireAcceleration()];
    if (coordinated) {
      final minVel = Math.min(velocities[0], velocities[1]);
      velocities[0] = minVel;
      velocities[1] = minVel;
      final minAcc = Math.min(accelerations[0], accelerations[1]);
      accelerations[0] = minAcc;
      accelerations[1] = minAcc;
    }
    final trajectory = Trajectory.generateStateToState({position: from, velocity: [0.0, 0.0], acceleration: [0.0, 0.0]},
      to,
      {velocity: velocities, acceleration: accelerations, jerk: [for (limit in accelerations) limit * 500.0]});
    final limits = ValidationLimits(2, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...2) {
      limits.velocity(joint, velocities[joint] * 1.01);
      limits.acceleration(joint, accelerations[joint] * 1.01);
      limits.jerk(joint, accelerations[joint] * 600.0);
    }
    final made = ExecutionPlan.create(trajectory,
      limits,
      Int64.ofInt(1),
      {positions: from, velocities: [0.0, 0.0], accelerations: [0.0, 0.0]},
      {position: [0.01, 0.01], velocity: [0.01, 0.01], acceleration: [0.01, 0.01]});
    trajectory.dispose();
    return made;
  }

  /**
   * A motor's pulley follows both axes, so no axis owns it: it is a derived joint, and the axis planner (the one jogging
   * and homing use) projects it from the axes' trajectories instead of refusing the machine.
   */
  public function testDerivedPulleysFollowBothAxes():Void {
    final scene = SceneArtifact.decode(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "CoreXY plotter scene has no assembly definition";
    final model = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    model.materializeLimits(true);
    final runtime = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile(), 1);
    final names = [for (joint in model.joints) joint.id];
    final blueprints = [for (id in ["x", "y"]) materia.motion.axis.MotionAxisBlueprint(id,
      [id],
      -0.05,
      0.05,
      0.5,
      5.0,
      {homePosition: 0.0})];
    final expanded = materia.motion.robot.MotionAxisCouplings.expand(blueprints, runtime, names);
    final derived = materia.motion.robot.MotionAxisCouplings.derived(expanded, runtime, names);
    final ids = [for (joint in derived.followers) names[joint]];
    std.Comparison.sort(ids);
    check(ids.join(",")
      == "idlerAFront-turn,idlerARear-turn,idlerBFront-turn,idlerBRear-turn,pulleyA-turn,pulleyB-turn",
      'the motor pulleys and the idlers that turn with both belts follow both axes, got $ids');
    for (joint in derived.followers) check(derived.termsOf(joint).length == 2, "each follows two axes");
    final owned = [for (axis in expanded) for (id in axis.jointIds) id];
    check(!owned.contains("pulleyA-turn") && owned.contains("idlerAStart-turn"),
      "a gantry idler belongs to the one axis it follows, a motor pulley to none");

    final axes = [for (axis in expanded) materia.motion.axis.MotionAxis(axis, names)];
    final planner = materia.motion.robot.AxisPlanner(axes, 0.01, derived);
    final trajectory = planner.plan([for (_ in names) 0.0],
      {targets: [materia.motion.AxisTarget("x", 0.03), materia.motion.AxisTarget("y", -0.02)],
      options: null}).trajectory;
    var worst = 0.0;
    var moved = 0.0;
    final steps = 40;
    for (step in 0...steps + 1) {
      final state = trajectory.evaluate(trajectory.durationSeconds() * step / steps);
      for (joint in derived.followers) {
        var wanted = 0.0;
        for (term in derived.termsOf(joint)) wanted += term.ratio * state.positions[term.leader] + term.offset;
        worst = Math.max(worst, Math.abs(state.positions[joint] - wanted));
        moved = Math.max(moved, Math.abs(state.positions[joint]));
      }
    }
    check(moved > 0.1, 'the motor pulleys turn with the move: $moved rad');
    check(worst < 1e-9, 'each pulley is the sum of its belts\' terms along the whole plan: $worst');
    trajectory.dispose();
  }

  /**
   * Both motors serve both axes, so the plan check adds what each axis asks of a motor: along a diagonal one
   * motor stands almost still, and the other carries both axes' force.
   */
  public function testPlanCheckAddsTheAxesOnASharedMotor():Void {
    final scene = SceneArtifact.decode(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "CoreXY plotter scene has no assembly definition";
    var model = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    model = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(model));
    final options = PlanCheckOptions();
    final check = PlanCheck(model, ["x", "y"], options);
    final loads = check.axisLoads();
    this.check(loads.length == 2 && loads[0].motors.length == 2 && loads[1].motors.length == 2,
      "each axis is carried by both motors");
    for (load in loads) {
      this.check(load.assumed.contains("belt stiffness")
        && load.assumed.contains("stepper inductance") && load.assumed.contains("rotor inertia"),
        "part assumptions survive the assembly bridge and RobotModel codec into the axis load");
    }

    final found = ["motorA", "motorB"];
    for (load in loads) {
      for (motor in load.motors) {
        this.check(found.contains(motor.actuator.id),
          "and they are the plotter's two");
      }
    }
    near(loads[0].motors[0].share, 0.5, "each motor carries half of an axis's force", 1e-12);
    var worstDeviation = 0.0;
    // At the planner's motor limits, no move stalls; accuracy still reflects actual belt stretch.
    for (move in [[0.03, 0.0], [0.0, 0.03], [0.03, 0.03], [0.03, -0.03]]) {
      final honest = plan(model, [0.0, 0.0], move, 1.0, options.steady);
      final result = check.check(honest, 1, 0.0);
      worstDeviation = Math.max(worstDeviation, result.worstDeviation);
      this.check([for (finding in result.diagnostics) if (finding.kind
        != materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.Accuracy) finding].length == 0,
        'a move to ${move} at the axes\' limits passes: ${[for (d in result.diagnostics) d.toString()]} ratio ${result.worstTorqueRatio}');
      honest.dispose();
    }
    this.check(worstDeviation > 0.0, "the actual belts predict nonzero CoreXY deflection");
    println('corexy belt accuracy: ${Math.fround(worstDeviation * 1e6) / 1000} mm worst deviation at planned limits');
    // Far above them, a move along one axis overloads both motors alike. On a
    // diagonal, motor A stands still but must hold the unequal X/Y inertial
    // loads; at ten times the allowed acceleration that holding load also
    // exceeds its torque ceiling.
    function flagged(move:Array<Float>):String {
      final rough = plan(model, [0.0, 0.0], move, 10.0, options.steady, move[0] == move[1]);
      final result = check.check(rough, 2, 0.0);
      for (diagnostic in result.diagnostics) {
        final accuracy = diagnostic.kind == materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.Accuracy;
        this.check((diagnostic.assumed.contains("belt stiffness")) == accuracy,
          "only accuracy findings use the belt stiffness assumption");
        this.check(diagnostic.describe().contains("assumed:"), "findings expose the assumptions they use");
      }

      final names = [for (diagnostic in result.diagnostics) if (diagnostic.kind
        == materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.StepperStall) diagnostic.subject];
      std.Comparison.sort(names);
      rough.dispose();
      return names.join(",");
    }
    this.check(flagged([0.03, 0.0]) == "motorA,motorB", "x alone overloads both motors");
    this.check(flagged([0.0, 0.03]) == "motorA,motorB", "y alone overloads both motors");
    final diagonal = flagged([0.03, 0.03]);
    var motorASpeedRatio = 0.0;
    for (load in loads) {
      for (motor in load.motors) {
        if (motor.actuator.id == "motorA") motorASpeedRatio += motor.ratio;
      }
    }
    near(motorASpeedRatio, 0.0, "motor A stands still on an X=Y diagonal", 1e-9);
    this.check(diagonal == "motorA,motorB",
      'the unequal inertial loads also overload the stationary motor on a violent diagonal: $diagonal');
  }
}
