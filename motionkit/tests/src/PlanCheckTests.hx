import machinekit.assembly.LinearAxis;
import machinekit.motionbridge.MachineKitRobotCompiler;
import motionkit.MotionOptions;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.AxisKinematics;
import motionkit.robot.HandlingPlanRunner;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.PlanCheck.PlanCheckOptions;
import motionkit.robot.PlanCheck;
import motionkit.robot.PlanCheckSummary;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.robot.StepperSlip;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.PlanDiagnostic;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.core.CoupledJoint;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.manipulation.Manipulator;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.ServoDrive;
import robotkit.model.ActuatorDrive.StepperDrive;
import robotkit.model.Encoder;
import robotkit.model.EncoderKind;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.SteadyLoads;
import robotkit.model.TorqueSpeedCurve;
import robotkit.model.Transmission;
import robotkit.runtime.EncoderMonitor;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Vec3;
import std.Int64;

/**
 * The plan check against a one-axis machine: a 10 kg slide on a Tr10 x 2 screw (pi * 1000 rad per
 * metre at 40%, a 0.02 N m nut drag, a drive's stiffness and backlash only where stated) turned
 * by one motor. The numbers are worked from the model: motor torque = rotor inertia * alpha +
 * force / (ratio * efficiency) + drag.
 */
class PlanCheckTests extends MotionKitTestSupport {
  static inline var SCREW_RATIO = 3141.592653589793;

  /** The machine: `axis` is the slide's direction; `drive` is the motor's drive kind. */
  function machine(axis:Array<Float>, servo:Bool, stiffness:Float = 0.0, backlash:Float = 0.0):RobotModel {
    var model = new RobotModel("plan-check-axis");
    var frame = model.addLink(new Link("frame"));
    var table = model.addLink(new Link("table"));
    var rotor = model.addLink(new Link("rotor"));
    table.mass = 10.0;
    rotor.mass = 0.2;
    rotor.centerOfMass = [0.0, 0.0, 0.0];
    rotor.inertiaTensor = [1e-5, 0.0, 0.0, 0.0, 1e-5, 0.0, 0.0, 0.0, 4e-6];
    var slide = model.addJoint(new Joint("slide", JointType.Prismatic, frame, table));
    slide.axis = axis;
    slide.limits = new JointLimits(-1.0, 1.0);
    var screw = model.addJoint(new Joint("screw", JointType.Continuous, frame, rotor));
    screw.limits = new JointLimits(-1e9, 1e9);
    screw.armature = 3e-5;
    var lead = new JointCoupling("lead", "slide", "screw", SCREW_RATIO, 0.0);
    lead.efficiency = 0.4;
    lead.drag = 0.02;
    lead.stiffness = stiffness;
    lead.backlash = backlash;
    model.addCoupling(lead);
    var motor = new Actuator("motor", 0.63, 137.1, Transmission.SimpleTransmission("screw", 1.0, 0.0));
    if (servo) {
      motor.maxEffort = null;
      motor.maxRate = null;
      motor.drive = new ServoDrive(0.3, 1.2, 300.0, 500.0, 3e-5, 4096.0);
    } else {
      // A NEMA 23 on 24 V: 1.26 N m to 68.6 rad/s, then falling as 1 / speed.
      motor.microsteps = 16;
      motor.maxStepRate = 200000;
      motor.drive = new StepperDrive(200.0,
        3e-5,
        1.26,
        new TorqueSpeedCurve([0.0, 68.6, 137.2, 274.4], [1.26, 1.26, 0.63, 0.315]));
    }
    model.addActuator(motor);
    return model;
  }

  /** A plan of one joint moving `distance` within the given speed and acceleration, and its check. */
  function plan(distance:Float,
      velocity:Float,
      acceleration:Float,
      ?start:Float = 0.0,
      ?events:Array<motionkit.event.TimedEvent>):ExecutionPlan {
    var trajectory = Trajectory.generateStateToState([start],
      [0.0],
      [0.0],
      [start + distance],
      [velocity],
      [acceleration],
      [acceleration * 500.0]);
    var limits = new ValidationLimits(1, Int64.ofInt(1), Int64.ofInt(1));
    limits.velocity(0, velocity * 1.01);
    limits.acceleration(0, acceleration * 1.01);
    limits.jerk(0, acceleration * 600.0);
    var made = ExecutionPlan.create(trajectory,
      limits,
      Int64.ofInt(1),
      [start],
      [0.0],
      [0.0],
      [0.01],
      [0.01],
      [0.01],
      events);
    trajectory.dispose();
    return made;
  }

  /** Mid-plan candidates restore the source state, independently of worker look-ahead. */
  @:access(motionkit.robot.PlanCheck) public function testCheckHistory():Void {
    var model = machine([1.0, 0.0, 0.0], false, 200000.0, 5e-5);
    var checker = new PlanCheck(model, ["slide"]);
    var forward = plan(0.1, 0.02, 1.0), back = plan(-0.1, 0.02, 1.0, 0.1);
    var captured = checker.checkCaptured(forward, 0, 0.0);
    var anchor = Int64.fromFloat(forward.durationSeconds * 0.5e9);
    var restored = captured.history.at(forward, anchor);
    // The worker has already planned the reverse, so its end state is deliberately wrong for this anchor.
    checker.check(back, 1, 0.0);
    var candidate = restored.check(back, 2, 0.0);
    near(candidate.worstDeviation,
      (10.0 + 5.0) / 200000.0 + 5e-5,
      "source-clock history preserves reversal backlash after worker look-ahead",
      1e-6);
    var repeated = captured.history.at(forward, anchor).check(back, 2, 0.0);
    near(repeated.worstDeviation,
      candidate.worstDeviation,
      "checking a discarded candidate does not advance retained history",
      1e-12);
    var untouched = checker.check(back, 3, 0.0);
    near(untouched.worstDeviation,
      (10.0 + 5.0) / 200000.0,
      "candidate checks leave worker reversal state unchanged",
      1e-6);
    var copied = forward.retain();
    forward.dispose();
    near(captured.history.at(copied, anchor).check(back, 4, 0.0).worstDeviation,
      candidate.worstDeviation,
      "check history outlives the original native plan owner",
      1e-12);
    var refused = false;
    try captured.history.at(back, anchor) catch (_:Exception) refused = true;
    check(refused, "a different trajectory cannot borrow the source check history");
    refused = false;
    try captured.history.at(copied, Int64.ofInt(-1)) catch (_:Exception) refused = true;
    check(refused, "negative source check clocks refuse");
    refused = false;
    try captured.history.at(copied,
      Int64.fromFloat(copied.durationSeconds * 1e9) + Int64.ofInt(1)) catch (_:Exception) refused = true;
    check(refused, "source check clocks beyond the publication refuse");
    copied.dispose();
    back.dispose();

    var eventPlan = plan(0.1,
      0.02,
      1.0,
      0,
      [
        new motionkit.event.TimedEvent(Int64.ofInt(10000000),
          "motion.gear/0",
          motionkit.event.EventValue.Process("gear.begin", 0)),
        new motionkit.event.TimedEvent(Int64.ofInt(10000000),
          "motion.gear/0",
          motionkit.event.EventValue.Process("gear.term/1/100/1", 2)),
        new motionkit.event.TimedEvent(Int64.ofInt(30000000),
          "motion.gear/0",
          motionkit.event.EventValue.Process("gear.release", 0))
      ]);
    var eventHistory = new PlanCheck(model, ["slide"]).checkCaptured(eventPlan, 0, 0.0).history;
    var before = eventHistory.at(eventPlan, Int64.ofInt(9999999));
    refused = false;
    try before.gears.observe("motion.gear/0",
      motionkit.event.EventValue.Process("gear.engage", 0)) catch (_:Exception) refused = true;
    check(refused, "future gear events are absent before the source clock");
    var during = eventHistory.at(eventPlan, Int64.ofInt(10000000));
    during.gears.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.engage", 0));
    var duringTerms = during.gears.active.get(0);
    if (duringTerms == null) throw "expected active staged gear terms";
    near(duringTerms[0].ratio, 2, "same-tick staged gear events restore in stable order", 1e-12);
    var after = eventHistory.at(eventPlan, Int64.ofInt(30000000));
    refused = false;
    try after.gears.observe("motion.gear/0",
      motionkit.event.EventValue.Process("gear.engage", 0)) catch (_:Exception) refused = true;
    check(refused, "source-clock release removes staged gear terms");
    eventPlan.dispose();

    var gears = new motionkit.robot.GearCheckState(model);
    gears.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.begin", 0));
    gears.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.term/1/100/1", 2));
    var snapshot = gears.copy();
    gears.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.quantum", 0.125));
    gears.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.engage", 0));
    snapshot.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.engage", 0));
    var gearsTerms = gears.active.get(0);
    var snapshotTerms = snapshot.active.get(0);
    if (gearsTerms == null || snapshotTerms == null) throw "expected active gear terms";
    near(gearsTerms[0].quantum, 0.125, "source staged encoder term changed", 1e-12);
    near(snapshotTerms[0].quantum, 0, "checkpoint staged terms are independent", 1e-12);
    var active = snapshot.copy();
    snapshotTerms.push(new robotkit.execution.GearTerm(1, 3, 0, 0));
    var terms = active.active.get(0);
    check(terms != null && terms.length == 1, "active checkpoint term arrays are independent");
    snapshot.observe("motion.gear/0", motionkit.event.EventValue.Process("gear.release", 0));
    check(active.active.exists(0) && gears.active.exists(0), "release cannot mutate another gear checkpoint");
  }

  function kinds(result:PlanCheckResult, kind:PlanDiagnosticKind):Int {
    var count = 0;
    for (diagnostic in result.diagnostics) if (diagnostic.kind == kind) count++;
    return count;
  }

  /** Drive rejection occurs before the first chunk reaches the runtime, and a whole move is checked once. */
  public function testDirectMotionRunsPlanCheck():Void {
    var blueprint = MachineKitRobotCompiler.compileLinearAxis(new LinearAxis(23, 10, 80), "x", 0.05, 0.2);
    for (actuator in blueprint.model.actuators) actuator.drive = new StepperDrive(200.0,
      3e-5,
      0.0001,
      new TorqueSpeedCurve([0.0, 1000.0], [0.0001, 0.0001]));
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(blueprint.runtime);
    var robot = new SimulatedRobot("checked-direct",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    var recording = new robotkit.recording.RobotRecording();
    var machine = new motionkit.robot.MotionSystem(new robotkit.recording.RecordingRobot(robot, recording), blueprint);
    var directCheck = machine.planCheck;
    if (directCheck == null) throw "direct machine has no planCheck";
    directCheck.options.rejects = true;
    var rejected = false;
    try machine.moveAxes([new motionkit.AxisTarget("x", 0.07)],
      new MotionOptions(0.05, 0.2)) catch (error:Exception) rejected = '$error'.indexOf("plan check") >= 0;
    check(rejected, "a direct move rejects a predicted stall");
    check(machine.planChecks.flagged == 1, "the direct rejection retains its findings");
    for (command in recording.commands) switch command {
      case ExecutionPlan(_):
        throw "a rejected drive check must not submit motion";
      case _:
    }
    machine.reset();
    harness.step(Int64.ofInt(1));
    directCheck.options.rejects = false;
    machine.planChecks.reset();
    machine.moveAxes([new motionkit.AxisTarget("x", 0.07)], new MotionOptions(0.05, 0.2));
    var tick = 0;
    while (machine.isMoving() && tick < 1000) {
      machine.update();
      harness.step(Int64.ofInt(++tick));
    }
    check(!machine.isMoving(), "a report-only direct move completes");
    check(machine.planChecks.plans == 1 && machine.planChecks.flagged == 1,
      "refilling a direct move checks its whole trajectory only once");
    harness.dispose();
  }

  public function testServoStreamRunsPlanCheck():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) {
      joint.limits.velocity = 2.0;
      joint.limits.maxAcceleration = 4.0;
    }
    var actuator = new Actuator("weak-servo",
      null,
      null,
      Transmission.SimpleTransmission(fixture.model.joints[0].id, 1.0, 0.0));
    actuator.drive = new ServoDrive(0.00001, 0.00002, 100.0, 200.0, 1e-3, 4096.0);
    fixture.model.addActuator(actuator);
    var blueprint = robotkit.runtime.RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("checked-servo",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var recording = new robotkit.recording.RobotRecording();
    var session = new motionkit.robot.ServoSession(new robotkit.recording.RecordingRobot(robot, recording),
      fixture.arm,
      0.01,
      1e-3,
      1e-4,
      new motionkit.robot.ServoPlan.ServoPlanOptions(Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision)));
    var servoCheck = session.planCheck;
    if (servoCheck == null) throw "servo session has no planCheck";
    servoCheck.options.rejects = true;
    check(session.command(new motionkit.kinematics.Twist6(0.0, 0.0, 0.0, 0.0, 0.0, 0.1),
      1,
      session.nowNs() + Int64.ofInt(100000000)) == null,
      "a live servo command is accepted");
    var rejected = false;
    try session.update() catch (error:Exception) rejected = '$error'.indexOf("plan check") >= 0;
    check(rejected && session.planChecks.flagged == 1, "a live servo chunk rejects a predicted overload");
    check(recording.commands.length == 0, "an overloaded servo chunk never reaches the runtime");
    session.dispose();
    harness.dispose();
  }

  public function testPlanningLimits():Void {
    // Belt idlers need a sourced derivative envelope even without a drive of
    // their own. Reverse dependency order also exercises a chained follower.
    var followers = new RobotModel("passive-jerk-envelopes");
    var followerBase = followers.addLink(new Link("base"));
    for (id in ["leaf", "sum", "first", "second", "unknown", "partial"]) {
      var link = followers.addLink(new Link(id + "-link"));
      var joint = followers.addJoint(new Joint(id, JointType.Prismatic, followerBase, link));
      joint.limits = new JointLimits(-1, 1, 1, null, 1);
      if (id == "first") joint.limits.setJerk(8, "first drive fixture assumption");
      if (id == "second") joint.limits.setJerk(2, "second drive fixture assumption");
    }
    followers.addCoupling(new JointCoupling("sum-leaf", "sum", "leaf", -0.5, 0.25));
    followers.addCoupling(new JointCoupling("first-sum", "first", "sum", -2, 0.5));
    followers.addCoupling(new JointCoupling("second-sum", "second", "sum", 3, -0.25));
    followers.addCoupling(new JointCoupling("first-partial", "first", "partial", 1, 0));
    followers.addCoupling(new JointCoupling("unknown-partial", "unknown", "partial", 1, 0));
    followers.materializeLimits();
    near(followers.joints[1].limits.requireJerk(), 22, "summed follower jerk uses absolute ratios");
    near(followers.joints[0].limits.requireJerk(), 11, "chained follower jerk reaches reverse-ordered joints");
    check(followers.joints[0].limits.jerkSource.indexOf("first drive fixture") >= 0
      && followers.joints[0].limits.jerkSource.indexOf("second drive fixture") >= 0,
      "derived follower jerk retains every contributing source");
    check(followers.joints[3].limits.requireJerk() == 2
      && followers.joints[4].limits.maxJerk == null && followers.joints[5].limits.maxJerk == null,
      "unknown leader terms remain unknown without changing a known drive");
    var sumMechanical = followers.joints[1].mechanicalLimits;
    var firstMechanical = followers.joints[2].mechanicalLimits;
    if (sumMechanical == null || firstMechanical == null) throw "Missing materialized mechanical snapshot";
    check(sumMechanical.maxJerk == null, "derived follower jerk does not become an independent mechanical rating");
    check(RobotRuntimeCompiler.compile(followers, new robotkit.profile.RobotProfile()).joints[1].maxJerk == 22,
      "compiled runtime receives the derived follower jerk");
    sumMechanical.setJerk(7, "explicit follower fixture cap");
    followers.materializeLimits();
    check(followers.joints[1].limits.requireJerk() == 7
      && followers.joints[1].limits.jerkSource == "explicit follower fixture cap",
      "an authored follower cap retains its value and source");
    sumMechanical.clearJerk();
    firstMechanical.clearJerk();
    followers.materializeLimits();
    check(followers.joints[0].limits.maxJerk == null && followers.joints[1].limits.maxJerk == null,
      "removing a leader rating clears stale derived follower jerk");
    // Authored unequal axis jerk boxes remain in force. A planner retaining
    // every motor row need not also divide a shaft bound by two axes.
    var summed = new RobotModel("jerk-row-envelope");
    var base = summed.addLink(new Link("base"));
    for (id in ["x", "y", "shaft"]) {
      var link = summed.addLink(new Link(id + "-link"));
      var joint = summed.addJoint(new Joint(id,
        id == "shaft" ? JointType.Continuous : JointType.Prismatic, base, link));
      joint.limits = new JointLimits(-1, 1, 1);
      joint.limits.setJerk(id == "x" ? 8 : id == "y" ? 2 : 10, "Explicit row-envelope fixture");
    }
    summed.addCoupling(new JointCoupling("x-shaft", "x", "shaft", 1, 0));
    summed.addCoupling(new JointCoupling("y-shaft", "y", "shaft", 1, 0));
    near(summed.coupledLimits("x").requireJerk(), 5, "independent box reserves both axes");
    near(summed.coupledLimits("x", null, true).requireJerk(), 8, "motor-row mode retains authored X jerk");
    near(summed.coupledLimits("y", null, true).requireJerk(), 2, "motor-row mode retains authored Y jerk");
    near(summed.coupledLimits("shaft", null, true).requireJerk(), 10, "motor-row mode retains shaft jerk");
    // Same slide and acceleration: weaker springs and lower damping must reserve more rapid clearance.
    var stiff = machine([1.0, 0.0, 0.0], false, 10.0);
    stiff.couplings[0].dampingRatio = 1.0;
    var critical = robotkit.model.DriveLoads.rapidDisplacement(stiff, ["slide"])[0];
    stiff.couplings[0].dampingRatio = 0.1;
    var ringing = robotkit.model.DriveLoads.rapidDisplacement(stiff, ["slide"])[0];
    check(ringing > critical * 2.0,
      "rapid clearance covers bounded repeated excitation, not just a single step overshoot");
    stiff.couplings[0].stiffness = 1.0;
    check(robotkit.model.DriveLoads.rapidDisplacement(stiff, ["slide"])[0] > ringing,
      "a softer drive needs more rapid clearance at the same acceleration");
    stiff.couplings[0].dampingRatio = 0.0;
    var undamped = false;
    try robotkit.model.DriveLoads.rapidDisplacement(stiff, ["slide"]) catch (_:Exception) undamped = true;
    check(undamped, "an undamped spring cannot claim a finite bounded-input rapid displacement");
    var model = machine([1.0, 0.0, 0.0], false);
    var armLink = model.addLink(new Link("arm-link"));
    var arm = model.addJoint(new Joint("arm", JointType.Revolute, model.links[0], armLink));
    arm.limits = new JointLimits(-1.0, 1.0, 0.7);
    var steady = new SteadyLoads();
    var limits = PlanningLimits.of(model, ["slide", "arm"], steady, 1.5, [3.0, 7.0]);
    near(limits.velocity[0],
      model.coupledLimits("slide", steady).requireVelocity(),
      "planning uses the screw's coupled speed");
    near(limits.acceleration[0],
      model.coupledLimits("slide", steady).requireAcceleration(),
      "planning derives slide acceleration after steady loads");
    near(limits.acceleration[1], 1.5, "missing arm acceleration uses the named default");
    check(arm.limits.maxAcceleration == null, "planning defaults do not rewrite the physical model");
    check(limits.jerk[0] == 3.0 && limits.jerk[1] == 7.0, "jerk limits are per joint");
    check(limits.assumptions.length == 1 && limits.assumptions[0].indexOf("arm") >= 0,
      "the acceleration fallback is reported against its joint");
    arm.limits.maxAcceleration = 0.4;
    var authored = PlanningLimits.of(model, ["arm"]);
    near(authored.acceleration[0], 0.4, "an authored acceleration wins over the fallback");
    check(authored.assumptions.length == 1 && authored.assumptions[0].indexOf("jerk") >= 0,
      "an unstated jerk cap is reported as assumed");
    arm.limits.setJerk(4.0, "OM-R1 fixture: declared arm-drive engineering assumption");
    var explicitJerk = PlanningLimits.of(model, ["arm"]);
    near(explicitJerk.jerk[0], 4.0, "model jerk is used without an acceleration heuristic");
    check(explicitJerk.jerkProvenance[0].indexOf("arm-drive") >= 0 && explicitJerk.assumptions.length == 0,
      "stated jerk keeps its provenance and avoids a default assumption");
    near(PlanningLimits.of(model, ["arm"], null, 2.0, [8.0]).jerk[0],
      4.0,
      "a planning request cannot exceed the stated drive jerk");
    var shaft = [for (joint in model.joints) if (joint.id != "slide" && joint.id != "arm") joint][0];
    shaft.limits.setJerk(6.0, "OM-R1 fixture: screw motor jerk assumption");
    var coupledJerk = model.coupledLimits("slide");
    near(coupledJerk.requireJerk(), 6.0 / SCREW_RATIO, "motor jerk is converted through the screw in SI joint units");
    check(coupledJerk.maxJerk != null && coupledJerk.jerkSource.indexOf("screw motor") >= 0,
      "a coupled motor's jerk reaches the driven joint with its source");
    check(coupledJerk.copy().jerkSource == coupledJerk.jerkSource, "limit snapshots retain jerk provenance");
    arm.limits.velocity = null;
    var message = "";
    try PlanningLimits.of(model, ["arm"]) catch (error:Exception) message = '$error';
    check(message.indexOf("arm") >= 0 && message.indexOf("velocity") >= 0,
      "an unknown speed is rejected by joint name rather than invented");
    model.materializeLimits();
    check(model.joints[0].limits.maxJerk != null, "materialization preserves the derived jerk ceiling");
    var stored = robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(model));
    var previousObj = std.json.Json.parse(robotkit.model.RobotModelCodec.encode(model).toString()).unwrap().asObject();
    if (previousObj == null) throw "Encoded RobotModel must be a JSON object";
    var updatedFields = [
      for (entry in previousObj) entry.name == "schemaVersion" ? new std.json.JsonField("schemaVersion",
        std.json.JsonValue.Integer(Int64.ofInt(robotkit.model.RobotModel.CURRENT_VERSION - 1))) : entry
    ];
    var previousRefused = false;
    try robotkit.model.RobotModelCodec
      .decode(std.bytes.Bytes
      .ofString(std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of(updatedFields)))))
    catch (error:Exception) previousRefused =
      '$error'.indexOf("Unsupported RobotModel schema version") >= 0;
    check(previousRefused, "the previous model format cannot silently acquire or discard jerk provenance");
    near(stored.joints[0].limits.requireJerk(),
      coupledJerk.requireJerk(),
      "the model artifact retains its effective jerk ceiling");
    var storedMechanical = stored.joints[1].mechanicalLimits;
    if (storedMechanical == null) throw "Model artifact lost mechanical limits";
    check(storedMechanical.jerkSource == shaft.limits.jerkSource,
      "the model artifact retains the original motor jerk provenance");
    storedMechanical.clearJerk();
    stored.joints[1].limits.clearJerk();
    stored.materializeLimits();
    check(stored.joints[0].limits.maxJerk == null && stored.joints[0].limits.jerkSource == "",
      "removing a source clears its previously derived jerk rather than preserving a stale claim");
  }

  /** Missions on an XYZ screw machine use drive caps and submit accepted runtime segments. */
  public function testHandlingUsesCoupledLimits():Void {
    var axis = new motionkit.axis.MotionAxis(new motionkit.axis.MotionAxisBlueprint("x", ["x"], -0.15, 0.15, 0.1, 0.2,
      0.0, [1.0], [0.0]),
      ["c", "x"]);
    var planner = new motionkit.robot.AxisPlanner([axis], 0.01);
    var homingMove = planner.plan([0.3,
      0.0], {targets: [new motionkit.AxisTarget("x", 0.04)], options: null}).trajectory;
    for (sample in 0...11) {
      var state = homingMove.evaluate(homingMove.durationSeconds() * sample / 10);
      near(state.positions[0], 0.3, "homing keeps the unmapped C axis at its starting position");
      near(state.velocities[0], 0.0, "homing commands no C velocity");
      near(state.accelerations[0], 0.0, "homing commands no C acceleration");
    }
    throws(() -> planner.planRetarget(new motionkit.trajectory.TrajectoryState([0.3, 0.0], [0.1, 0.0], [0.0, 0.0], [
      0.0,
      0.0
    ]),
      [new motionkit.AxisTarget("x", 0.04)],
      null),
      "an unmapped moving rotary joint still needs an axis mapping");
    var model = new RobotModel("handling-screw-xyz");
    var base = model.addLink(new Link("base"));
    var parent = base;
    var ids = ["x", "y", "z"];
    var axes = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    var rates = [2.5, 1.25, 2.0];
    for (index in 0...3) {
      var id = ids[index];
      var carriage = model.addLink(new Link(id + "-carriage"));
      carriage.mass = 2.0;
      var slide = model.addJoint(new Joint(id, JointType.Prismatic, parent, carriage));
      slide.axis = axes[index];
      slide.limits = new JointLimits(-0.15, 0.15);
      var rotor = model.addLink(new Link(id + "-rotor"));
      rotor.mass = 0.1;
      rotor.inertiaTensor = [1e-5, 0.0, 0.0, 0.0, 1e-5, 0.0, 0.0, 0.0, 1e-5];
      var shaft = model.addJoint(new Joint(id + "-turn", JointType.Continuous, base, rotor));
      shaft.limits = new JointLimits(-1e9, 1e9);
      shaft.axis = axes[index];
      shaft.armature = 3e-5;
      var coupling = new JointCoupling(id + "-screw", id, shaft.id, 100.0, 0.0);
      coupling.efficiency = 0.4;
      model.addCoupling(coupling);
      var actuator = new Actuator(id + "-motor",
        0.63,
        rates[index],
        Transmission.SimpleTransmission(shaft.id, 1.0, 0.0));
      actuator.microsteps = 16;
      actuator.maxStepRate = 200000;
      actuator.drive = new StepperDrive(200.0, 3e-5, 1.26, new TorqueSpeedCurve([0.0, 100.0], [1.26, 1.26]));
      model.addActuator(actuator);
      parent = carriage;
    }
    model.materializeLimits();
    var flange = model.addFrame(new Frame("flange", parent));
    var group = new Manipulator(model, base.id, flange.id);
    var planning = PlanningLimits.ofGroup(group, null, 2.0, [2.0, 4.0, 6.0]);
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("tool.hold", ProcessEventValue.Digital(false), false));
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("handling",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var runner = HandlingPlanRunner.create(robot,
      group,
      () -> runtime.pollEvents(),
      "tool.hold",
      planning,
      0.02,
      0.08,
      0.02,
      0.02,
      0.001);
    check((runner.motion.compiler.jointPathPlanner is motionkit.robot.StructuredJointPathPlanner),
      "handling uses geometric ladder planning instead of legacy path solving");
    for (index in 0...3) {
      near(runner.motion.compiler.maxVelocity[index],
        rates[index] / 100.0,
        'handling joint ${ids[index]} plans at its coupled speed');
      check(runner.motion.compiler.maxAcceleration[index] == planning.acceleration[index]
        && runner.motion.compiler.maxJerk[index] == planning.jerk[index],
        "handling preserves each joint's acceleration and jerk");
    }
    // A parallel gripper may skip its opening wait only from measured, settled jaws.
    var feedbackBlueprint = new robotkit.runtime.RobotRuntimeBlueprint(1, 2, 3);
    for (index in 0...2) {
      var jaw = new robotkit.runtime.RobotRuntimeJointBlueprint(index, 1, 0, index + 1,
        index == 0 ? 0.0 : -0.01, index == 0 ? 0.01 : 0.0, null);
      jaw.overtravel = 0.0001;
      feedbackBlueprint.joints.push(jaw);
    }
    feedbackBlueprint.couplings.push(new robotkit.runtime.RobotRuntimeJointCouplingBlueprint(0, 1, -1.0, 0.0));
    feedbackBlueprint.cylinderDrives.push(new robotkit.runtime.RobotRuntimeCylinderDriveBlueprint(0,
      new robotkit.model.ActuatorDrive.PneumaticDrive(0.02, 0.005, 0.01, 0.1, 600000,
      "air", "extend", "retract", false, 1.0)));
    feedbackBlueprint.sensors.push(new robotkit.runtime.RobotRuntimeSensorBlueprint("grasp", "joint_switch",
      "", "", 1, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0], 0.0, 8, 10.0, 0.0, 1, 0.0, 0.0, 0));
    var feedback = new robotkit.control.PneumaticGripperFeedback(feedbackBlueprint, "grasp");
    var observed = (q:Array<Float>, dq:Array<Float>) -> new robotkit.runtime.RobotSnapshot(Int64.ofInt(1),
      Int64.ofInt(1), Int64.ofInt(1), 0, 0, 0, 0, q, dq, [
        0.0,
        0.0
      ]);
    var open = observed([-0.00005, 0.00005], [0.0, 0.0]);
    check(feedback.isOpen(open, Digital(false)), "both jaws settled in their open cushions confirm opening");
    check(!feedback.isOpen(open, Digital(true)), "a closed logical command cannot confirm opening");
    check(!feedback.isOpen(observed([0.0, -0.002], [0.0, 0.0]), Digital(false)),
      "the follower must be open too");
    check(!feedback.isOpen(observed([0.002, 0.0], [0.0, 0.0]), Digital(false)),
      "the cylinder jaw must be open too");
    check(!feedback.isOpen(observed([0.0, 0.0], [0.0, 0.01]), Digital(false)),
      "a moving follower retains the opening dwell");
    check(!feedback.isOpen(observed([Math.NaN, 0.0], [0.0, 0.0]), Digital(false)),
      "invalid observations retain the opening dwell");
    check(!feedback.isOpen(observed([-0.001, 0.0], [0.0, 0.0]), Digital(false)),
      "travel beyond the physical cushion cannot confirm opening");
    check(!feedback.isOpen(observed([0.0, 0.0], [0.01, 0.0]), Digital(false)),
      "a moving cylinder jaw retains the opening dwell");
    check(!new robotkit.control.PneumaticGripperFeedback(feedbackBlueprint, "missing").isOpen(open, Digital(false)),
      "missing feedback cannot confirm opening");
    feedbackBlueprint.cylinderDrives[0] = new robotkit.runtime.RobotRuntimeCylinderDriveBlueprint(0,
      new robotkit.model.ActuatorDrive.PneumaticDrive(0.02, 0.005, 0.01, 0.1, 600000,
      "air", "extend", "retract", false, -1.0));
    var reversed = new robotkit.control.PneumaticGripperFeedback(feedbackBlueprint, "grasp");
    check(reversed.isOpen(observed([0.01005, -0.01005], [0.0, 0.0]), Digital(false)),
      "reversed cylinders open at the opposite pair of stops");
    check(!reversed.isOpen(open, Digital(false)), "reversed cylinders cannot use their closing stops as open feedback");
    var ready = false;
    var physicalRunner = new HandlingPlanRunner(runner.motion, runner.channel, runner.home, runner.homePose,
      runner.approachHeight, runner.travelSpeed, runner.contactSpeed, runner.dwell, 0.0, true, () -> ready);
    var probe = new Vec3(0.04, 0.03, 0.06);
    var waiting = physicalRunner.program(probe, true).ops;
    switch waiting[1] {
      case Dwell(_): check(true, "unconfirmed opening waits before approach");
      case _: throw "unconfirmed opening must wait";
    }
    ready = true;
    var alreadyOpen = physicalRunner.withApproachDistance(0.03).program(probe, true).ops;
    switch alreadyOpen[0] {
      case SetOutput(_, Digital(false)): check(true, "confirmed opening still reasserts its command");
      case _: throw "opening command must remain";
    }
    switch alreadyOpen[1] {
      case MoveL(_, _, _, _, _): check(true, "confirmed opening approaches without a redundant dwell");
      case _: throw "confirmed opening must approach";
    }
    switch alreadyOpen[4] {
      case Dwell(_): check(true, "the closing dwell remains after contact");
      case _: throw "closing must retain its dwell";
    }
    check(alreadyOpen.length == waiting.length - 1, "opening confirmation removes only the pre-opening dwell");
    var contact = new Vec3(0.04, 0.03, 0.06);
    var free = runner.program(contact, true).ops;
    var fixed = runner.program(contact, true, spatialkit.Quat.fromAxisAngle(new Vec3(0, 0, 1), Math.PI / 2)).ops;
    switch free[0] {
      case MoveL(_, _, _, _, freedom):
        check(freedom == motionkit.path.OrientationPolicy.FreeAboutTool, "ordinary handling leaves spin free");
      case _:
        throw "handling must approach linearly";
    }
    switch fixed[0] {
      case MoveL(_, _, _, _, freedom):
        check(freedom == motionkit.path.OrientationPolicy.Interpolated,
          "approach turns smoothly to the requested heading");
      case _:
        throw "handling must approach linearly";
    }
    switch fixed[1] {
      case MoveL(pose, _, _, _, freedom):
        check(freedom == motionkit.path.OrientationPolicy.Fixed, "requested handling orientation fixes spin");
        near(pose.qz, Math.sin(Math.PI / 4), "an explicit handling orientation fixes the requested yaw");
      case _:
        throw "handling must approach linearly";
    }
    switch free[free.length - 1] {
      case MoveJ(_, _, _):
        check(true, "free-orientation handling returns to its home joints");
      case _:
        throw "free-orientation handling must end at home";
    }
    switch fixed[fixed.length - 1] {
      case MoveL(_, _, _, _, freedom):
        check(freedom == motionkit.path.OrientationPolicy.Fixed,
          "oriented handling stops at the raised pose and keeps the carried part's orientation");
      case _:
        throw "oriented handling must leave the part at its safe raised pose";
    }
    runner.run(new Vec3(0.04, 0.03, 0.06), true);
    var tick = 0;
    while (!runner.completed() && runner.failure() == null && tick < 8000) {
      runner.update(0.01);
      harness.step(Int64.ofInt(++tick));
      var snapshot = robot.snapshot();
      for (index in 0...3) {
        var joint = [for (slot in 0...model.joints.length) if (model.joints[slot].id == ids[index]) slot][0];
        check(Math.abs(snapshot.velocities.get(joint)) <= planning.velocity[index] + 1e-6,
          "every handling segment stays within the drive-derived speed");
      }
    }
    check(runner.completed() && runner.failure() == null,
      'the runtime accepts the entire handling program (${runner.failure()})');
    check(runner.motion.checks.plans > 0 && runner.motion.checks.count(PlanDiagnosticKind.StepperStall) == 0,
      "every handling plan is checked and no screw motor stalls");
    check(runner.motion.planningMetrics().numericIkSolves == 0,
      "Cartesian handling worker uses model-derived candidates without numeric pose IK");
    harness.dispose();
  }

  public function testPlanCheck():Void {
    var partial = machine([1.0, 0.0, 0.0], false, 2000.0);
    var unrelated = partial.addJoint(new Joint("first",
      JointType.Prismatic,
      partial.links[0],
      partial.addLink(new Link("first-body"))));
    unrelated.limits = new JointLimits(-1.0, 1.0);
    partial.joints.remove(unrelated);
    partial.joints.unshift(unrelated);
    partial.addActuator(new Actuator("first-motor", 1.0, 1.0, Transmission.SimpleTransmission("first", 1.0, 0.0)));
    var one = new PlanCheck(partial, ["slide"]);
    var oneElastic = one.axisLoads().length > 0 ? one.axisLoads()[0].elastic : null;
    this.check(one.axisLoads().length == 1 && one.axisLoads()[0].axis == "slide"
      && oneElastic != null && oneElastic.deflections([10.0]).length == 1,
      "a partial plan uses its own driven axis even when another comes first in the model");
    var options = new PlanCheckOptions();
    options.steady = new SteadyLoads(5.0);
    var flat = machine([1.0, 0.0, 0.0], false);
    var upright = machine([0.0, 0.0, 1.0], false);

    // The planner's own limits, with the steady loads taken off, never ask for more than the drive gives.
    var limits = flat.coupledLimits("slide", options.steady);
    var free = flat.coupledLimits("slide");
    check(limits.requireAcceleration() < free.requireAcceleration(),
      "steady loads leave less force to accelerate with");
    // force = 0.4 * 0.63 * pi*1000 less the nut's drag and rail friction, over mass and rotor inertia.
    var force = 0.4 * (0.63 - 0.02) * SCREW_RATIO - 5.0;
    var expected = force / (10.0 + 0.4 * (4e-6 + 3e-5) * SCREW_RATIO * SCREW_RATIO);
    near(limits.requireAcceleration(),
      expected,
      "acceleration under steady loads is the force left over the inertia",
      1e-9);
    var honest = plan(0.1, limits.requireVelocity(), limits.requireAcceleration());
    var result = new PlanCheck(flat, ["slide"], options).check(honest, 7, 0.0);
    check(result.diagnostics.length == 0, 'a plan at the planner\'s own limits passes: ${result.diagnostics}');
    check(result.worstTorqueRatio > 0.4 && result.worstTorqueRatio <= 1.0 + 1e-6,
      'and comes within the curve: ${result.worstTorqueRatio}');
    check(result.worstMotor == "motor", "the worst motor is named");
    honest.dispose();

    // Three times the acceleration is more than the curve gives: a stall, named by op, motor and axis.
    var rough = plan(0.1, limits.requireVelocity(), 3.0 * limits.requireAcceleration());
    var stalled = new PlanCheck(flat, ["slide"], options).check(rough, 12, 0.0);
    check(kinds(stalled, PlanDiagnosticKind.StepperStall) == 1,
      "a plan beyond the pull-out curve is flagged once per motor");
    var found = stalled.diagnostics[0];
    check(found.opIndex == 12 && found.subject == "motor"
      && found.axis == "slide" && found.value > found.limit && found.samples > 0 && found.ratio() > 1.0,
      "the finding names its op, motor, axis and how far over it is");
    check(found.describe(40).indexOf("line 40, op 12") >= 0 && found.describe().indexOf("% over") > 0,
      'and reads as a sentence: ${found.describe(40)}');
    rough.dispose();

    // Gravity on a vertical axis: the motor holds the load against gravity, 10 kg through pi*1000 rad/m at 40%.
    var hold = new PlanCheck(upright, ["slide"], options);
    var loads = hold.axisLoads()[0];
    near(loads.gravityForce, 10.0 * 9.80665, "a vertical axis carries its weight", 1e-9);
    near(new PlanCheck(flat, ["slide"], options).axisLoads()[0].gravityForce,
      0.0,
      "a horizontal axis carries none",
      1e-9);
    var up = loads.motorTorque(loads.motors[0],
      0.01, 0.0, 5.0),
      side = new PlanCheck(flat, ["slide"], options).axisLoads()[0].motorTorque(loads.motors[0],
        0.01,
        0.0,
        5.0);
    near(up - side,
      10.0 * 9.80665 / (SCREW_RATIO * 0.4),
      "gravity adds its force through the ratio and the screw's efficiency",
      1e-9);
    // Going down, the load drives the motor back through the screw: it needs less than it gave going up.
    var down = loads.motorTorque(loads.motors[0], -0.01, 0.0, 5.0);
    check(Math.abs(down) < Math.abs(up), "a load driving the motor needs less torque");
    // The same plan on the vertical axis comes nearer the limit.
    var gentle = plan(0.1, 0.02, 1.0);
    var onFlat = new PlanCheck(flat, ["slide"], options).check(gentle, 0, 0.0);
    var onUpright = new PlanCheck(upright, ["slide"], options).check(gentle, 0, 0.0);
    check(onUpright.worstTorqueRatio > onFlat.worstTorqueRatio,
      "a vertical axis asks more of its motor than a horizontal one");
    // A cutting force on feed moves adds against the motion, and only on moves at or below the feed limit.
    var cutting = options.copy();
    cutting.cuttingForce = 200.0;
    cutting.cuttingFeedLimit = 0.03;
    var feed = new PlanCheck(flat, ["slide"], cutting).check(gentle, 0, 0.02);
    var rapid = new PlanCheck(flat, ["slide"], cutting).check(gentle, 0, 0.5);
    check(feed.worstTorqueRatio > onFlat.worstTorqueRatio
      && Math.abs(rapid.worstTorqueRatio - onFlat.worstTorqueRatio) < 1e-12,
      "a cutting force applies to feed moves and not to rapids");
    gentle.dispose();

    // Past the speed the curve has torque for, a stepper cannot go at all.
    var fast = plan(0.5, 0.3, 1.0);
    var tooFast = new PlanCheck(flat, ["slide"], options).check(fast, 1, 0.0);
    check(kinds(tooFast, PlanDiagnosticKind.StepperStall) == 1 && tooFast.diagnostics[0].limit == 0.0,
      "a stepper asked for more speed than its curve reaches has no torque to give");
    fast.dispose();

    // A servo: peak torque bounds each sample, rated torque bounds the RMS over the plan.
    var servo = machine([1.0, 0.0, 0.0], true);
    var servoLimits = servo.coupledLimits("slide");
    near(servoLimits.requireVelocity(), 500.0 / SCREW_RATIO, "a servo's axis speed comes from its maximum speed", 1e-9);
    var brisk = plan(0.002, 0.1, 0.9 * servoLimits.requireAcceleration());
    var servoResult = new PlanCheck(servo, ["slide"], options).check(brisk, 3, 0.0);
    check(kinds(servoResult, PlanDiagnosticKind.ServoPeakTorque) == 0,
      "a servo under its peak torque is not flagged for it");
    check(kinds(servoResult, PlanDiagnosticKind.ServoRatedTorque) == 1,
      "but its RMS torque over a hard move is above the rated torque");
    var servoFinding = servoResult.diagnostics[0];
    check(servoFinding.value > servoFinding.limit && Math.abs(servoFinding.limit - 0.3) < 1e-12,
      "the RMS finding gives the rated torque as its limit");
    brisk.dispose();
    var violent = plan(0.002, 0.1, 4.0 * servoLimits.requireAcceleration());
    check(kinds(new PlanCheck(servo, ["slide"], options).check(violent, 3, 0.0), PlanDiagnosticKind.ServoPeakTorque)
      == 1,
      "a servo over its peak torque is flagged");
    violent.dispose();
    var easy = plan(0.1, 0.02, 0.3);
    check(new PlanCheck(servo, ["slide"], options).check(easy, 3, 0.0).diagnostics.length == 0,
      "an easy move passes on a servo");
    easy.dispose();

    // Accuracy: a drive 200 N/mm stiff stretches by force over stiffness; the nut's backlash adds on a reversal.
    var belt = machine([1.0, 0.0, 0.0], false, 200000.0, 5e-5);
    var tight = options.copy();
    tight.tolerance = 1e-4;
    var forward = plan(0.1, 0.02, 1.0);
    var accuracy = new PlanCheck(belt, ["slide"], tight);
    var first = accuracy.check(forward, 0, 0.0);
    // 10 kg at 1 m/s² plus 5 N of rail friction, over 200 N/mm.
    near(first.worstDeviation, (10.0 * 1.0 + 5.0) / 200000.0, "a drive stretches by force over stiffness", 1e-6);
    check(first.worstAxis == "slide" && first.diagnostics.length == 0, "within tolerance it passes");
    var back = plan(-0.1, 0.02, 1.0, 0.1);
    var second = accuracy.check(back, 1, 0.0);
    near(second.worstDeviation,
      (10.0 * 1.0 + 5.0) / 200000.0 + 5e-5,
      "a reversal between plans adds the nut's backlash",
      1e-6);
    check(kinds(second, PlanDiagnosticKind.Accuracy) == 1 && second.diagnostics[0].subject == "slide",
      "and is flagged when the total passes the tolerance");
    var jolt = plan(0.1, 0.05, 5.0);
    var harder = accuracy.check(jolt, 2, 0.0);
    check(kinds(harder, PlanDiagnosticKind.Accuracy) == 1 && harder.worstDeviation > 2e-4,
      "a harder move stretches the drive further");
    forward.dispose();
    back.dispose();
    jolt.dispose();

    // The summary adds results up.
    var summary = new PlanCheckSummary();
    summary.add(stalled);
    summary.add(result);
    check(summary.plans == 2 && summary.flagged == 1 && summary.count(PlanDiagnosticKind.StepperStall) == 1
      && summary.worstMotor == "motor" && summary.worstTorqueRatio >= stalled.worstTorqueRatio,
      "the summary counts plans and findings");
  }

  /**
   * A stepper pushed over its pull-out curve loses sync: the check says how far the axis falls behind
   * its command, and `StepperSlip` turns that into offsets on the axis and the joints coupled to it.
   * A plan the check passes loses nothing.
   */
  public function testStepperSlip():Void {
    var options = new PlanCheckOptions();
    options.steady = new SteadyLoads(5.0);
    var flat = machine([1.0, 0.0, 0.0], false);
    var limits = flat.coupledLimits("slide", options.steady);
    var honest = plan(0.1, limits.requireVelocity(), limits.requireAcceleration());
    var passed = new PlanCheck(flat, ["slide"], options).check(honest, 0, 0.0);
    check(passed.diagnostics.length == 0 && passed.slips.length == 0, "a plan within the curve loses no steps");
    honest.dispose();

    var rough = plan(0.1, limits.requireVelocity(), 3.0 * limits.requireAcceleration());
    var stalled = new PlanCheck(flat, ["slide"], options).check(rough, 4, 0.0);
    check(stalled.slips.length == 1, "a plan over the curve loses steps on its axis");
    var slip = stalled.slips[0];
    check(slip.axis == "slide" && slip.motors.length == 1 && slip.motors[0] == "motor",
      "the slip names the axis and its motor");
    check(slip.total() > 0.0 && slip.total() < 0.1, 'the axis falls behind by part of the move: ${slip.total()}');
    near(slip.steps,
      slip.total() * SCREW_RATIO / (2.0 * Math.PI / 200.0),
      "lost distance is lost full steps through the ratio",
      1e-9);
    check(slip.steps > 1.0, 'enough to be several full steps: ${slip.steps}');
    near(slip.lostAt(0.0), 0.0, "nothing is lost before the motor leaves its curve", 1e-12);
    near(slip.lostAt(1e3), slip.total(), "all of it is lost by the end", 1e-12);
    var mid = slip.lostAt(0.5 * (slip.times[0] + slip.times[slip.times.length - 1]));
    check(mid > 0.0 && mid < slip.total(), "and it builds up while the motor is over the curve");
    rough.dispose();

    // A servo over its peak is not a slip: only steppers lose steps.
    var servo = machine([1.0, 0.0, 0.0], true);
    var violent = plan(0.002, 0.1, 4.0 * servo.coupledLimits("slide").requireAcceleration());
    check(new PlanCheck(servo, ["slide"], options).check(violent, 0, 0.0).slips.length == 0, "a servo never slips");
    violent.dispose();

    // The offsets reach the axis and what turns with it, and are kept until reset.
    var offsets = new Map<Int, Float>();
    var carrying = new StepperSlip([new CoupledJoint(1, 0, SCREW_RATIO, 0.0)],
      ["slide" => 0],
      (joint, offset) -> offsets.set(joint, offset));
    carrying.start(stalled);
    carrying.update(0.0);
    check(!carrying.slipped(), "no slip before the plan is over the curve");
    carrying.update(1e3);
    near(carrying.lost("slide"), slip.total(), "the slip carries out the check's total", 1e-12);
    var axisOffset = offsets.get(0), screwOffset = offsets.get(1);
    check(axisOffset != null && screwOffset != null, "the axis and its screw both get an offset");
    if (axisOffset == null || screwOffset == null) return;
    near(axisOffset, -slip.total(), "the axis sits behind its command", 1e-12);
    near(screwOffset, -slip.total() * SCREW_RATIO, "the screw it turns follows through the coupling", 1e-9);
    carrying.start(null);
    carrying.update(5.0);
    near(carrying.lost("slide"), slip.total(), "the error is kept after the plan", 1e-12);
    carrying.start(stalled);
    carrying.update(1e3);
    near(carrying.lost("slide"), 2.0 * slip.total(), "and adds up over plans", 1e-12);
    carrying.reset();
    var axisBack = offsets.get(0), screwBack = offsets.get(1);
    check(!carrying.slipped() && axisBack == 0.0 && screwBack == 0.0, "reset puts the joints back on their command");
  }

  /**
   * Runs a program through a simulated XYZ gantry whose steppers are `weak` (they cannot hold the move, so the plan
   * check predicts slip) or strong, with an encoder on the X motor, and returns what the encoder monitor saw.
   */
  function gantryRun(weak:Bool):GantryRun {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(new machinekit.gantry.Gantry(new machinekit.gantry.GantrySpec(80, 80, 80)),
      0.1,
      0.4);
    var model = blueprint.model;
    for (actuator in model.actuators) {
      actuator.maxEffort = weak ? 0.002 : 1e7;
      actuator.maxRate = weak ? 100.0 : 1e5;
      var torque = weak ? 0.004 : 1e7;
      actuator.drive = new StepperDrive(200.0,
        3e-5,
        torque,
        new TorqueSpeedCurve([0.0, actuator.requireRate()], [torque, torque]));
    }
    // Explicit motor feedback detects lost steps; the load-side scale measures carriage error.
    model.addEncoder(Encoder.perRevolution("x.encoder",
      blueprint.axes[0].jointIds[1], EncoderKind.Incremental, 2000.0));
    model.addEncoder(Encoder.perMillimetre("x.scale", "x", EncoderKind.Incremental, 200.0));
    var ids = [for (joint in model.joints) joint.id];
    // Resolve the physical rotor response and the two-full-step encoder bound. At 10 ms the
    // strong fixture's ordinary sampled tracking lag alone crosses that bound.
    var step = 0.001;
    var harness = new SimulationHarness(step);
    var runtime = harness.simulation.addRobot(blueprint.runtime);
    var robot = new SimulatedRobot("gantry",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var homing = new motionkit.robot.MotionSystem(robot, blueprint);
    homing.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
    var tick = 1;
    harness.step(Int64.ofInt(tick));
    homing.home();
    while (homing.homingStatus() != "Complete" && tick < 60000) {
      harness.step(Int64.ofInt(++tick));
      homing.update(step);
    }
    check(homing.homingStatus() == "Complete", "Slip fixture establishes physical home references");
    var solver = new AxisKinematics(blueprint);
    var limits = new ValidationLimits(ids.length,
      Int64.ofInt(blueprint.runtime.revision),
      runtime.snapshot().calibrationRevision);
    var scales = [for (_ in ids) 0.0];
    for (axis in blueprint.axes) for (slot in 0...axis.jointIds.length) scales[ids.indexOf(axis.jointIds[slot])] =
      Math.abs(axis.jointScales[slot]);
    var speeds = [for (joint in model.joints) joint.limits.requireVelocity()];
    var accelerations = [for (joint in model.joints) joint.limits.requireAcceleration()];
    var jerks = [for (scale in scales) 20.0 * scale];
    for (joint in 0...ids.length) {
      var bound = model.joints[joint].limits;
      limits.position(joint, bound.lower, bound.upper);
      limits.velocity(joint, speeds[joint]);
      limits.acceleration(joint, accelerations[joint]);
      limits.jerk(joint, jerks[joint]);
    }
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      speeds,
      accelerations,
      jerks,
      [for (_ in jerks) "PlanCheckTests explicit scenario jerk input"],
      new StartTolerances([for (scale in scales) 0.00001 * scale],
      [for (scale in scales) 0.02 * scale],
      [for (scale in scales) 0.02 * scale]));
    compiler.planCheck = new PlanCheck(model, ids, new PlanCheckOptions());
    var goal = [for (_ in ids) 0.0];
    for (slot in 0...blueprint.axes[0].jointIds.length) goal[ids.indexOf(blueprint.axes[0].jointIds[slot])] =
      blueprint.axes[0].jointScales[slot] * 0.05;
    var moving = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      new MotionOptions(), Blend.ExactStop)]);
    var motion = new ManipulatorMotion(robot,
      compiler,
      _ -> null,
      function() return {events: [], overflow: false},
      [for (joint in 0...ids.length) joint]);
    var slip = new StepperSlip([for (coupling in model.couplings) new CoupledJoint(ids.indexOf(coupling.follower),
      ids.indexOf(coupling.leader),
      coupling.ratio,
      coupling.offset)],
      [for (joint in 0...ids.length) ids[joint] => joint],
      (joint, offset) -> harness.simulation.setJointSlip(0, joint, offset));
    motion.slip = slip;
    var monitor = new EncoderMonitor(model, [for (_ in ids) 0.0]);
    motion.run(moving);
    var guard = 0;
    var snapshot = runtime.physicalTrackingObservation();
    while (!motion.completed && motion.failure == null && guard++ < 30000) {
      motion.update(step);
      harness.step(Int64.ofInt(++tick));
      snapshot = runtime.physicalTrackingObservation();
      monitor.observe(snapshot.positions, snapshot.setpointPositions, tick * step);
    }
    var result = new GantryRun(monitor,
      slip,
      motion.completed,
      motion.failure,
      snapshot.positions[0],
      snapshot.setpointPositions[0]);
    result.motorJoint = blueprint.axes[0].jointIds[1];
    result.motorRatio = blueprint.axes[0].jointScales[1] / blueprint.axes[0].jointScales[0];
    result.diagnostics = [for (diagnostic in motion.checks.diagnostics) diagnostic.toString()];
    harness.dispose();
    return result;
  }

  /**
   * A stepper pushed over its curve slips in the simulation, keeps the error, and a motor-side encoder sees it
   * against the command. A plan the motors can hold slips nowhere and the encoder stays quiet.
   */
  public function testEncoderSeesStepperSlip():Void {
    var weak = gantryRun(true);
    check(weak.completed, 'the weak machine runs its program (${weak.failure})');
    check(weak.slip.slipped() && weak.slip.lost("x") > 0.0, 'its X axis lost distance: ${weak.slip.lost("x")}');
    check(weak.position < weak.commanded - 1e-4,
      'the simulated axis ends behind its command: ${weak.position} against ${weak.commanded}');
    near(weak.commanded - weak.position, weak.slip.lost("x"), "by the distance the plan check predicted", 1e-5);
    check(weak.monitor.faults(), "the encoder faults");
    var found = weak.monitor.findings[0];
    check(found.kind == robotkit.runtime.EncoderMonitor.EncoderFindingKind.LostSteps
      && found.encoder == "x.encoder" && found.joint == weak.motorJoint,
      'and names lost steps on the encoder\'s joint: ${found}');
    check(found.motor.length > 0
      && found.steps > robotkit.runtime.EncoderMonitor.STEPPER_BOUND_STEPS && found.error * weak.motorRatio < 0.0,
      'with the motor, how many steps, and the sign: ${found.describe()}');
    var seen = weak.monitor.pathError("x.scale");
    near(Math.abs(seen.last), weak.slip.lost("x"), "the encoder reads the error that was kept", 5e-6);

    var strong = gantryRun(false);
    check(strong.completed && !strong.slip.slipped() && !strong.monitor.faults(),
      'motors that hold the move lose nothing and the encoder is quiet: ${strong.completed} ${strong.failure} ${strong.slip.lost("x")} ${strong.monitor.findings} ${strong.diagnostics}');
    near(strong.position, strong.commanded, "the axis ends on its command", 1e-6);
  }

  /**
   * A motor-side encoder cannot see what sits between the motor and the load, a load-side one can: the same
   * command with the load 0.3 mm short of it (belt stretch) is no fault for the motor and a path error for the scale.
   */
  public function testLoadSideEncoderReportsPathError():Void {
    var model = machine([1.0, 0.0, 0.0], false);
    model.addEncoder(Encoder.perRevolution("motor.encoder", "screw", EncoderKind.Incremental, 4096.0, true));
    model.addEncoder(Encoder.perMillimetre("axis.scale", "slide", EncoderKind.Absolute, 1000.0));
    var monitor = new EncoderMonitor(model, [0.0, 0.0]);
    check(monitor.motorSide(0) && !monitor.motorSide(1),
      "the encoder on the motor's joint is motor-side and the scale on the load's is load-side");
    // The slide is commanded to 20 mm and the screw to the matching turns, but the load only gets 19.7 mm.
    var turns = 0.02 * SCREW_RATIO;
    for (step in 1...11) {
      var fraction = step / 10.0;
      monitor.observe([0.0197 * fraction, turns * fraction], [0.02 * fraction, turns * fraction], step * 0.01);
    }
    check(!monitor.faults(), "a motor that is where it was told has not lost steps");
    var path = monitor.pathError("axis.scale");
    near(path.last, -0.0003, "the load-side scale reports the path error", 1e-6);
    check(path.peak >= Math.abs(path.last) - 1e-12 && path.rms > 0.0 && path.rms <= path.peak,
      "with its worst and RMS");
    near(monitor.pathError("motor.encoder").peak, 0.0, "while the motor-side encoder sees none of it", 1e-3);
    // Lost steps show on the motor-side encoder: the screw ends 40 full steps short of its command.
    var lost = 40.0 * 2.0 * Math.PI / 200.0;
    monitor.observe([0.02, turns - lost], [0.02, turns], 0.2);
    check(monitor.faults()
      && monitor.findings[0].encoder == "motor.encoder" && Math.abs(monitor.findings[0].steps - 40.0) < 1.0,
      'and names about 40 lost steps: ${monitor.findings}');
    // Counts are whole counts: the reading is the position to the nearest one.
    var reading = monitor.readings[1];
    near(reading.position(),
      Math.fround(0.02 * 1000.0 * 1000.0) / 1e6, "an absolute scale reports whole counts", 1e-12);
  }

  /**
   * The compiler runs the check on every plan it makes, reports it on the plan, and rejects the plan
   * only when asked to.
   */
  public function testCompilerRunsPlanCheck():Void {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(new machinekit.gantry.Gantry(new machinekit.gantry.GantrySpec(80, 80, 80)),
      0.1,
      0.4);
    var model = blueprint.model;
    // Motors that cannot hold their axes: a stepper of 0.002 N m against a 0.4 m/s² axis.
    for (actuator in model.actuators) {
      actuator.maxEffort = 0.002;
      actuator.maxRate = 100.0;
      actuator.drive = new StepperDrive(200.0, 3e-5, 0.004, new TorqueSpeedCurve([0.0, 100.0], [0.004, 0.004]));
    }
    var ids = [for (joint in model.joints) joint.id];
    var solver = new AxisKinematics(blueprint);
    var limits = new ValidationLimits(ids.length,
      Int64.ofInt(blueprint.runtime.revision),
      Int64.ofInt(blueprint.runtime.calibrationRevision));
    for (joint in 0...ids.length) {
      limits.position(joint, -1e9, 1e9);
      limits.velocity(joint, 1e6);
      limits.acceleration(joint, 1e6);
      limits.jerk(joint, 1e9);
    }
    function compiler(rejects:Bool):ProgramCompiler {
      var made = new ProgramCompiler(solver,
        limits,
        "work",
        [for (_ in ids) 1e6],
        [for (_ in ids) 1e6],
        [for (_ in ids) 1e9],
        [for (_ in ids) "PlanCheckTests explicit scenario jerk input"],
        StartTolerances.uniform(ids.length, 0.00001, 0.02, 0.02));
      var options = new PlanCheckOptions();
      options.rejects = rejects;
      made.planCheck = new PlanCheck(model, ids, options);
      return made;
    }
    var start = [for (_ in ids) 0.0];
    var goal = start.copy();
    for (axis in blueprint.axes) for (slot in 0...axis.jointIds.length) goal[ids.indexOf(axis.jointIds[slot])] =
      axis.jointScales[slot] * 0.05;
    var moving = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      new MotionOptions(), Blend.ExactStop)]);
    var compiled = compiler(false).compile(moving, start, Int64.ofInt(1));
    var plan = compiled.blocks[0].plans[0];
    var result = plan.checked;
    check(result != null, "the compiler checks the plans it makes");
    if (result == null) return;
    check(result.diagnostics.length > 0 && result.diagnostics[0].opIndex == 0 && result.worstTorqueRatio > 1.0,
      "a plan the weak motors cannot follow is flagged, naming its op");
    var plain = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in ids) 1e6],
      [for (_ in ids) 1e6],
      [for (_ in ids) 1e9],
      [for (_ in ids) "PlanCheckTests explicit scenario jerk input"],
      StartTolerances.uniform(ids.length, 0.00001, 0.02, 0.02));
    check(plain.compile(moving, start, Int64.ofInt(2)).blocks[0].plans[0].checked == null,
      "a compiler with no check leaves its plans unchecked");
    var rejected = false;
    try compiler(true).compile(moving,
      start, Int64.ofInt(3)) catch (error:Exception) rejected = '$error'.indexOf("plan check") >= 0;
    check(rejected, "a compiler set to reject refuses the plan");
  }
}

/** What a simulated gantry run left: the encoder monitor, the slip it suffered, and where its X axis ended against its command. */
private class GantryRun {
  public var motorJoint:String = "";
  public var motorRatio:Float = 1.0;
  public final monitor:EncoderMonitor;
  public final slip:StepperSlip;
  public final completed:Bool;
  public final failure:Null<String>;
  public final position:Float;
  public final commanded:Float;
  public var diagnostics:Array<String> = [];

  public function new(monitor:EncoderMonitor,
      slip:StepperSlip,
      completed:Bool,
      failure:Null<String>,
      position:Float,
      commanded:Float) {
    this.monitor = monitor;
    this.slip = slip;
    this.completed = completed;
    this.failure = failure;
    this.position = position;
    this.commanded = commanded;
  }
}
