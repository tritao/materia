import RobotKitRuntime;
import TrajectoryCore;
import machinekit.motionbridge.MachineKitRobotCompiler;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.HoldPolicy;
import motionkit.event.PathEvent;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.robot.AxisKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import motionkit.robot.SessionState;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.testing.RouterContourFixture;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.core.RobotCommand;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Transform3;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Path control of a running program: hold, resume and the published plans. */
class ProgramPathControlTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testProgramEndpointHoldResume():Void {
    testProgramPathControl(true);
  }

  public function testProgramPathControl(endpoint:Bool = false):Void {
    var exportDirectory = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_EXPORT");
    var curveConfig = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_CURVED_CONFIG");
    var curve = curveConfig == null ? null : new RouterControlFixture(curveConfig);
    var requestOnArc = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_ARC_REQUEST") == "1";
    if (requestOnArc && curve == null) throw "Arc request needs the curved router fixture";
    var nativeShaper = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_NATIVE_SHAPER");
    if (curve != null) nativeShaper = curve.shapeKind == "none" ? null : curve.shapeKind;
    if (nativeShaper != null
      && nativeShaper != "zv" && nativeShaper != "zvd") {
      throw "Native path-control shaper must be zv or zvd";
    }
    var requestOffsetMs = curve == null ? 0 : 1500;
    var requestOffset = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_START_MS");
    if (requestOffset != null) {
      var parsed = (switch Int.parse(requestOffset.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (curve == null
        || parsed == null || parsed < 0 || parsed > 4000) {
        throw "Curved request offset must be 0–4000 owner ticks";
      }
      requestOffsetMs = parsed;
    }
    var resumeFeed = 0.75;
    var resumeFeedText = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_RESUME_FEED");
    if (resumeFeedText != null) {
      var parsed = Float.parse(resumeFeedText.trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(parsed) || parsed <= 0 || parsed > 1) throw "Path-control resume feed must be in (0,1]";
      resumeFeed = parsed;
    }
    var postOverrideTicks = 20;
    var postOverride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_POST_OVERRIDE_MS");
    if (postOverride != null) {
      var parsed = (switch Int.parse(postOverride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 0 || parsed > 100) throw "Post-override hold delay must be 0–100 owner ticks";
      postOverrideTicks = parsed;
    }
    var starvation = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_STARVATION") == "1";
    if (curve != null && starvation) throw "Curved history fixture does not select withheld-window starvation";
    var hostTicks = starvation ? 20 : 1;
    var phases = starvation ? [0] : [200];
    var frame = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_FRAME_MS");
    if (frame != null) {
      var parsed = (switch Int.parse(frame.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 50) throw "Path-control host update must be 1–50 owner ticks";
      hostTicks = parsed;
    }
    var stride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE_STRIDE");
    if (stride != null) {
      var parsed = (switch Int.parse(stride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 1000) throw "Path-control phase stride must be 1–1000 owner ticks";
      phases = [for (tick in 0...1001) if (tick % parsed == 0 || tick >= 995) tick];
    }
    var selectedPhase = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE");
    if (selectedPhase != null) {
      var parsed = (switch Int.parse(selectedPhase.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 0 || parsed > 1000) throw "Path-control phase must be an owner tick in [0,1000]";
      phases = [parsed];
    }
    if (endpoint && (starvation || curve != null
      || nativeShaper != null)) {
      throw "Endpoint runner regression uses its ordinary unconfigured fixture";
    }
    for (shaped in (curve != null ? [curve.shapeKind != "none"] : nativeShaper == null ? [false, true]
      : [true])) {
      for (rapidRequests in (exportDirectory != null || endpoint || curve != null || starvation ? [false] : [
        false,
        true
      ])) {
        for (movingOverride in (exportDirectory != null || endpoint || starvation ? [false] : [
          false,
          true
        ])) {
          for (requestPhase in (exportDirectory == null ? phases : [0])) {
            var blueprint = curve?.blueprint()
              ?? MachineKitRobotCompiler.compileGantry(new machinekit.gantry.Gantry(new machinekit.gantry.GantrySpec(80,
              80, 80)),
              0.1,
              0.4);
            if (curve == null) {
              var modelIds = [for (joint in blueprint.model.joints) joint.id];
              for (axis in blueprint.axes) {
                for (i in 0...axis.jointIds.length) {
                  var joint = blueprint.model.joints[modelIds.indexOf(axis.jointIds[i])];
                  var maximum = 10 * Math.abs(axis.jointScales[i]);
                  var source = "Synthetic published runner fixture, not a hardware rating";
                  joint.limits.setJerk(maximum, source);
                  // The binding recomputes effective caps from the mechanical snapshot.
                  // State this synthetic drive claim there as well as in its current cap.
                  joint.mechanicalLimits?.setJerk(maximum, source);
                }
              }
              var deployed = RobotRuntimeCompiler.compile(blueprint.model,
                new robotkit.profile.RobotProfile(),
                blueprint.runtime.revision,
                blueprint.runtime.calibrationRevision);
              blueprint = new MotionSystemBlueprint(blueprint.model,
                deployed,
                blueprint.axes,
                blueprint.fixedTimestepSeconds);
            }
            blueprint.runtime.ownerPeriodNs = Int64.ofInt(1000000);
            blueprint.runtime.channels.push(new ProcessChannelDeclaration("flow.enabled",
              ProcessEventValue.Digital(false)));
            var harness = new SimulationHarness(0.001);
            var runtime = harness.simulation.addRobot(blueprint.runtime);
            if (curve != null && curve.placement.origin.any(value -> value != 0)) {
              harness.simulation.setJointPositions(0, curve.placement.origin);
              harness.step(Int64.ofInt(0));
            }
            var ids = [for (joint in blueprint.model.joints) joint.id];
            var robot = new PublicationObservingRobot("program-path-control",
              runtime,
              blueprint.model.name,
              [for (link in blueprint.model.links) link.name],
              ids);
            var tick = 0;
            // The Cartesian timing fixture starts at its declared fixed origin;
            // the physical gantry fixture still performs its normal switch homing.
            try tick = curve == null ? homeGantryFixture(blueprint, runtime, harness, robot) + 1 : 1;
            catch (error:Exception) {
              harness.dispose();
              throw error;
            }
            var solver = new AxisKinematics(blueprint);
            var scales = [for (_ in ids) 0.0];
            for (axis in blueprint.axes) {
              for (i in 0...axis.jointIds.length) {
                scales[ids.indexOf(axis.jointIds[i])] =
                  Math.abs(axis.jointScales[i]);
              }
            }
            var v = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
            var a = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
            var j = curve?.jerks?.copy() ?? [for (scale in scales) 10.0 * scale];
            var limits = new ValidationLimits(ids.length,
              Int64.ofInt(blueprint.runtime.revision),
              runtime.snapshot().calibrationRevision);
            for (i in 0...ids.length) {
              limits.velocity(i, v[i]);
              limits.acceleration(i, a[i]);
              limits.jerk(i, curve == null ? j[i] : curve.driveJerks[i]);
            }
            if (curve != null) {
              curve.claimContinuity(limits);
              for (i in 0...ids.length) limits.position(i, -0.5, 3.5);
            }
            var loweringTolerance = curve == null ? 1e-9 : 1e-6;
            var timing = new motionkit.planner.AffinePathTiming(loweringTolerance);
            if (shaped && nativeShaper != null) {
              timing = new motionkit.planner.AffinePathTiming(loweringTolerance,
                curve == null ? null : solver.affineMap(),
                motionkit.trajectory.InputShaper.named(nativeShaper,
                curve?.frequencyHz ?? 25,
                curve?.dampingRatio ?? 0.01).impulses);
            }
            var compiler = new ProgramCompiler(solver,
              limits,
              "work",
              v,
              a,
              j,
              [for (_ in ids) curve?.jerkSource ?? "Program path-control fixture explicit jerk"],
              StartTolerances.uniform(ids.length, curve == null ? 1e-6 : 1e-8, 1e-6, 1e-6),
              timing,
              curve == null ? 0.01 : 0.005,
              0.5,
              curve == null ? 0.005 : 1e-6,
              curve == null ? 0.02 : 1e-6,
              null,
              null,
              [for (scale in scales) 0.5 * scale],
              ids,
              blueprint.model.couplings,
              0.001) {
                maximumPathPlanSeconds = (exportDirectory != null
                  || curve != null || starvation || movingOverride) ? 1.0 : 0.25,
                planCheck = new motionkit.robot.PlanCheck(blueprint.model, ids)
              };
            if (shaped
              && nativeShaper == null) {
              compiler.shapeJoints([for (_ in ids) motionkit.trajectory.InputShaper.named("zv",
                25,
                0.01)]);
            }
            var motion = new ManipulatorMotion(robot,
              compiler,
              _ -> null,
              () -> runtime.pollEvents(),
              null,
              null,
              null,
              new motionkit.robot.PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001));
            try {
              var initial = [for (i in 0...ids.length) robot.snapshot().setpointPositions.get(i)];
              if (curve != null) {
                for (i in 0...3) {
                  near(initial[i],
                    curve.placement.origin[i],
                    "router initial physical pose reaches the ordinary runtime snapshot",
                    1e-12);
                }
              }
              var pose = solver.forward(initial);
              var goal = new Transform3(pose.x
                + (curve == null ? 0.04 : curve.placement.entry == "rapid-x" ? 0.3 * curve.placement.xSign : 0),
                pose.y,
                pose.z,
                pose.qx,
                pose.qy,
                pose.qz,
                pose.qw);
              var path:PosePath;
              var fixtureDescription:JsonValue = JsonValue.Null;
              if (curve == null) {
                path = new PosePath("work",
                  [new PoseLine(new PoseWaypoint(pose, 0.005, 0.02),
                  new PoseWaypoint(goal, 0.005, 0.02),
                  OrientationPolicy.Interpolated,
                  0.1,
                  0.01)]);
              }
              else {
                var fixture = RouterContourFixture.build(curve.placement.entry,
                  curve.placement.xOffset(),
                  curve.placement.origin[1],
                  curve.placement.xSign,
                  curve.placement.ySign,
                  curve.placement.origin[2]);
                path = fixture.path;
                fixtureDescription = PublishedSourceExport.obj([
                  new JsonField("placement", curve.placement.describe()),
                  new JsonField("geometry", PublishedSourceExport.describeGeometry(fixture.authored)),
                  new JsonField("arcs", JsonValue.Integer(Int64.ofInt(fixture.arcs))),
                  new JsonField("blends", JsonValue.Integer(Int64.ofInt(fixture.blends))),
                  new JsonField("entryDistanceM", JsonValue.Number(curve.placement.entry == "rapid-x" ? 0.3 : 0.0)),
                  new JsonField("planeZ", JsonValue.Number(curve.placement.origin[2]))
                ]);
              }
              var program = new MotionProgram([
                MotionOp.FollowPath(path,
                  "work",
                  curve == null ? 0.01 : 40 / 60,
                  [new PathEvent(0, "flow.enabled", EventValue.Digital(true), 0, HoldPolicy.RestoreOnResume)]),
                MotionOp.SetOutput("flow.enabled", EventValue.Digital(false))
              ]);
              var exported:Array<JsonValue> = [];
              if (exportDirectory
                != null) {
                robot.publicationObserver = value -> exported.push(PublishedSourceExport.capture(value));
              }
              if (starvation) {
                // Publish only the real compiler's first checked moving window and
                // model a worker delivering nothing further. Retain the generating
                // program/geometry in its source context, without a test runtime or
                // an alternate stopping implementation.
                var complete = compiler.compile(program, initial, Int64.ofInt(1));
                var blocks = complete.takeBlocks(), block = blocks[0], first = block.plans[0];
                check(!first.endsAtRest, "starvation fixture starts on a continuous publication");
                var only = new motionkit.robot.ProgramBlock([first],
                  [block.opIndices[0]],
                  null,
                  [block.pathLengths[0]],
                  [block.pathDistances[0]],
                  [block.pathTimes[0]]);
                for (owned in blocks) {
                  for (plan in owned.plans) {
                    if (plan != first) plan.dispose();
                  }
                }
                motion.runCompiled(new motionkit.robot.CompiledProgram([only], []));
                var stalled = @:privateAccess motion.planner;
                if (stalled == null) throw "Starvation fixture lost its publication owner";
                @:privateAccess stalled.blocks.blocks[0].complete = false;
                @:privateAccess stalled.blocks.done = false;
                @:privateAccess motion.waitForPlanning = false;
              } else {
                motion.run(program);
              }
              check(motion.failure == null,
                'path-control program starts through ordinary bounded planning: ${motion.failure}');
              var programStartTick = tick;
              function stepOwner():Void {
                if (tick % hostTicks == 0) motion.update(hostTicks * 0.001);
                harness.step(Int64.ofInt(tick++));
              }
              if (exportDirectory != null) {
                for (_ in 0...(curve == null ? 15000 : 50000)) {
                  stepOwner();
                  check(motion.failure == null,
                    'source export preserves ordinary production execution: ${motion.failure}');
                  if (motion.completed) break;
                }
                check(motion.completed && exported.length > 0, "source export completes actual admitted publications");
                // Use the same authored layout/binding as the app, rather than
                // inventing a step density or a motor-space map for serial replay.
                var referenced =
                  robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(blueprint.model));
                // Homing already completed on the ordinary fixture. This capture
                // qualifies referenced path execution, not switch-input deployment.
                referenced.switches.truncate(0);
                var binding = curve == null ? robotkit.device.DeviceBinding.bind(referenced,
                  robotkit.device.DeviceLayout.forActuators(referenced),
                  40000) : null;
                var bound = binding == null ? blueprint.runtime : RobotRuntimeCompiler.compile(binding.model,
                  new robotkit.profile.RobotProfile(),
                  blueprint.runtime.revision,
                  blueprint.runtime.calibrationRevision);
                var actuators = binding?.virtualActuators() ?? [];
                var sourceCycleSeconds = (tick - programStartTick) * 0.001;
                var report = PublishedSourceExport.obj([
                  new JsonField("schema", JsonValue.Text("motionkit-published-source-v2")),
                  new JsonField("shaped", JsonValue.Bool(shaped)),
                  new JsonField("fixture", fixtureDescription),
                  new JsonField("linkCount", JsonValue.Integer(Int64.ofInt(bound.linkCount))),
                  new JsonField("frameCount", JsonValue.Integer(Int64.ofInt(bound.frameCount))),
                  new JsonField("collisionApproximation", JsonValue.Integer(Int64.ofInt(bound.collisionApproximation))),
                  new JsonField("links", JsonValue.List([for (link in bound.links) PublishedSourceExport.obj([
                    new JsonField("mass", JsonValue.Number(link.mass)),
                    new JsonField("centerOfMass", PublishedSourceExport.floats(link.centerOfMass)),
                    new JsonField("inertiaTensor", PublishedSourceExport.floats(link.inertiaTensor))
                  ])])),
                  new JsonField("ownerPeriodNs", JsonValue.Text(Int64.toStr(blueprint.runtime.ownerPeriodNs))),
                  new JsonField("maximumPathPlanSeconds",
                    compiler.maximumPathPlanSeconds == null
                    ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
                  new JsonField("sourceCycleSeconds", JsonValue.Number(sourceCycleSeconds)),
                  new JsonField("binding", JsonValue.Text(binding == null
                    ? "Native host Cartesian executor; no actuator/device binding claimed"
                    : "DeviceBinding.bind(referenced model, DeviceLayout.forActuators(model), 40000)")),
                  new JsonField("switchScope",
                    JsonValue.Text("excluded after completed homing; referenced motion only")),
                  new JsonField("joints", JsonValue.List([for (joint in bound.joints) PublishedSourceExport.obj([
                    new JsonField("joint", JsonValue.Integer(Int64.ofInt(joint.joint))),
                    new JsonField("type", JsonValue.Integer(Int64.ofInt(joint.type))),
                    new JsonField("parentLink", JsonValue.Integer(Int64.ofInt(joint.parentLink))),
                    new JsonField("childLink", JsonValue.Integer(Int64.ofInt(joint.childLink))),
                    new JsonField("parentFramePosition", PublishedSourceExport.floats(joint.parentFramePosition)),
                    new JsonField("parentFrameRotation", PublishedSourceExport.floats(joint.parentFrameRotation)),
                    new JsonField("childFramePosition", PublishedSourceExport.floats(joint.childFramePosition)),
                    new JsonField("childFrameRotation", PublishedSourceExport.floats(joint.childFrameRotation)),
                    new JsonField("axis", PublishedSourceExport.floats(joint.axis)),
                    new JsonField("servoStiffness", JsonValue.Number(joint.servoStiffness)),
                    new JsonField("servoDamping", JsonValue.Number(joint.servoDamping)),
                    new JsonField("reflectedInertia", JsonValue.Number(joint.reflectedInertia)),
                    new JsonField("lower", JsonValue.Number(joint.lowerLimit)),
                    new JsonField("upper", JsonValue.Number(joint.upperLimit)),
                    new JsonField("velocity", PublishedSourceExport.nullableFloat(joint.maxRate)),
                    new JsonField("acceleration", PublishedSourceExport.nullableFloat(joint.maxAcceleration)),
                    new JsonField("jerk", PublishedSourceExport.nullableFloat(joint.maxJerk))
                  ])])),
                  new JsonField("couplings",
                    JsonValue.List([for (coupling in bound.couplings) PublishedSourceExport.obj([
                      new JsonField("leader", JsonValue.Integer(Int64.ofInt(coupling.leader))),
                      new JsonField("follower", JsonValue.Integer(Int64.ofInt(coupling.follower))),
                      new JsonField("ratio", JsonValue.Number(coupling.ratio)),
                      new JsonField("offset", JsonValue.Number(coupling.offset))
                    ])])),
                  new JsonField("actuators", JsonValue.List([for (actuator in actuators) PublishedSourceExport.obj([
                    new JsonField("id", JsonValue.Text(actuator.id)),
                    new JsonField("joint", JsonValue.Integer(Int64.ofInt(actuator.jointIndex))),
                    new JsonField("ratio", JsonValue.Number(actuator.ratio)),
                    new JsonField("offset", JsonValue.Number(actuator.offset)),
                    new JsonField("stepsPerUnit", JsonValue.Number(actuator.stepsPerUnit)),
                    new JsonField("minStepTicks", JsonValue.Integer(Int64.ofInt(actuator.minStepTicks))),
                    new JsonField("directionSetupTicks", JsonValue.Integer(Int64.ofInt(actuator.directionSetupTicks))),
                    new JsonField("skewBound", JsonValue.Number(actuator.skewBound)),
                    new JsonField("feedbackJoint", JsonValue.Integer(Int64.ofInt(actuator.feedbackJointIndex))),
                    new JsonField("feedbackRatio", JsonValue.Number(actuator.feedbackRatio)),
                    new JsonField("feedbackOffset", JsonValue.Number(actuator.feedbackOffset))
                  ])])),
                  new JsonField("channels", JsonValue.List([PublishedSourceExport.obj([
                    new JsonField("id", JsonValue.Text("flow.enabled")),
                    new JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
                    new JsonField("safeDigital", JsonValue.Integer(Int64.ofInt(0)))
                  ])])),
                  new JsonField("plans", JsonValue.List(exported))
                ]);
                Files.createDirectory(exportDirectory).unwrap();
                var destination = exportDirectory + "/source-" + (shaped ? "shaped" : "unshaped") + ".json";
                var payload = Json.print(report, "  ") + "\n";
                Files.writeText(destination, payload).unwrap();
                println("PUBLISHED_SOURCE_EXPORT " + Json.print(PublishedSourceExport.obj([
                  new JsonField("path", JsonValue.Text(destination)),
                  new JsonField("sha256", JsonValue.Text(Sha256.digest(Bytes.ofString(payload)).toHex())),
                  new JsonField("plans", JsonValue.Integer(Int64.ofInt(exported.length))),
                  new JsonField("cycleSeconds", JsonValue.Number(sourceCycleSeconds))
                ])));
                check(motion.shutdownPlanning() == 0, "exported source retires its planning worker");
                harness.dispose();
                continue;
              }
              if (endpoint) {
                var reached = false;
                for (_ in 0...10000) {
                  stepOwner();
                  check(motion.failure == null && !motion.completed,
                    "endpoint hold reaches its final moving publication");
                  var active = @:privateAccess motion.executor.plan;
                  var elapsed = @:privateAccess motion.executor.elapsedSeconds;
                  if (active != null && active.endsAtRest
                    && active.durationSeconds - elapsed <= 0.012 && active.durationSeconds - elapsed > 0.010) {
                    reached = true;
                    break;
                  }
                }
                check(reached, "endpoint request leaves a valid anchor inside the final publication");
              } else if (requestOnArc && curve != null) {
                var reached = false;
                for (_ in 0...30000) {
                  stepOwner();
                  check(motion.failure == null && !motion.completed, "arc request reaches the curved cutting section");
                  var position = robot.snapshot().setpointPositions;
                  if (curve.placement.onFirstArc(position.toArray())) {
                    reached = true;
                    break;
                  }
                }
                check(reached, "operator request is anchored inside the first authored arc");
                for (_ in 0...requestPhase) stepOwner();
              } else {
                for (_ in 0...(requestOffsetMs + requestPhase)) {
                  stepOwner();
                }
              }
              var requestAnchorMs = tick - programStartTick;
              var requestAnchorPosition = robot.snapshot().setpointPositions.toArray();
              var overrideRequestWallSeconds = 0.0;
              if (movingOverride) {
                var overrideBegan = std.time.Clock.unixTime();
                motion.setSpeedOverride(0.5);
                overrideRequestWallSeconds = std.time.Clock.unixTime() - overrideBegan;
                motion.update(0.001);
                harness.step(Int64.ofInt(tick++));
                for (_ in 0...postOverrideTicks) {
                  stepOwner();
                  check(motion.failure == null, 'moving override preserves certified execution: ${motion.failure}');
                  check(motion.session.state == Running, "moving override never enters Holding or Held");
                }
                motion.update(0.001);
                check(motion.progress().pathDistance >= 0 && motion.progress().pathDistance <= path.length() + 1e-10,
                  "executor override keeps progress in the original materialized path domain");
                check(switch runtime.channelValue("flow.enabled") {
                  case Digital(enabled):
                    enabled;
                  case _:
                    false;
                }, "moving override preserves the running process latch");
                if (rapidRequests) {
                  motion.setSpeedOverride(0.75);
                  motion.setSpeedOverride(1.25);
                  for (_ in 0...20) {
                    stepOwner();
                    check(motion.failure == null, 'superseding moving override stays healthy: ${motion.failure}');
                    check(motion.session.state == Running, "superseding moving override keeps the path running");
                  }
                }
              }
              var requestTick = tick, began = std.time.Clock.unixTime();
              if (!starvation) motion.hold();
              var holdRequestWallSeconds = std.time.Clock.unixTime() - began;
              for (_ in 0...2000) {
                stepOwner();
                check(motion.failure == null, 'certified program hold stays healthy: ${motion.failure}');
                if (motion.session.state == Held) break;
              }
              check(motion.session.state == Held,
                "program reaches Held after its certified brake and process handover");
              if (starvation) {
                check(motion.planningStarved && motion.failure == null,
                  "missing successor triggers a certified path hold before runtime underflow");
              }
              check(motion.progress().op == 0
                && motion.progress().pathDistance > 0 && motion.progress().pathDistance <= path.length() + 1e-10,
                "held program retains original operation and path progress after old look-ahead retirement");
              if (endpoint) {
                near(motion.progress().pathDistance,
                  path.length(),
                  "endpoint brake consumes the final path distance before empty-suffix resume",
                  1e-8);
              }
              else {
                check(motion.progress().pathDistance < path.length(), "ordinary hold retains a nonempty path suffix");
              }
              check(switch runtime.channelValue("flow.enabled") {
                case Digital(enabled):
                  !enabled;
                case _:
                  false;
              }, "certified rest applies the process hold policy");
              var emptyEndpointSuffix = false;
              if (endpoint) {
                var heldSource = @:privateAccess motion.executor.heldSource();
                check(heldSource != null, "near-end runner HOLD retains its physical source owner");
                if (heldSource == null) throw "Endpoint fixture lost its physical Held source";
                emptyEndpointSuffix = heldSource.plan.endsAtRest && Int64.compare(heldSource.timeNs,
                  Trajectory.nanoseconds(heldSource.plan.durationSeconds)) == 0;
                println("PROGRAM_ENDPOINT_HELD " + Json.print(PublishedSourceExport.obj([
                  new JsonField("shaped", JsonValue.Bool(shaped)),
                  new JsonField("emptySuffix", JsonValue.Bool(emptyEndpointSuffix)),
                  new JsonField("distance", JsonValue.Number(motion.progress().pathDistance)),
                  new JsonField("length", JsonValue.Number(path.length()))
                ])));
              }
              var heldTick = tick;
              var heldPositions = robot.snapshot().setpointPositions.toArray();
              for (_ in 0...20) {
                stepOwner();
              }
              for (i in 0...ids.length) {
                near(robot.snapshot().setpointPositions.get(i),
                  heldPositions[i],
                  "held program does not advance its path",
                  1e-10);
              }
              if (rapidRequests) {
                // Start preparing a resume revision while the executor remains Held,
                // then supersede it before its first publication can be admitted.
                motion.resume();
                motion.update(0.001);
                motion.hold();
                motion.setSpeedOverride(0.5);
                motion.resume();
                motion.update(0.001);
                motion.setSpeedOverride(0.75);
                motion.hold();
                for (_ in 0...5) {
                  stepOwner();
                }
                check(motion.session.state == Held,
                  "rapid requests retire unpublished resume revisions without releasing Held");
                for (i in 0...ids.length) {
                  near(robot.snapshot().setpointPositions.get(i),
                    heldPositions[i],
                    "cancelled resume revisions preserve certified rest",
                    1e-10);
                }
              }
              motion.setSpeedOverride(resumeFeed);
              motion.resume();
              for (_ in 0...(curve == null ? 10000 : 50000)) {
                stepOwner();
                check(motion.failure == null, 'original-path program resume stays healthy: ${motion.failure}');
                if (emptyEndpointSuffix) {
                  check(switch runtime.channelValue("flow.enabled") {
                    case Digital(enabled):
                      !enabled;
                    case _:
                      false;
                  }, "endpoint resume never re-enables the completed process output");
                }
                if (motion.completed) break;
              }
              check(motion.completed, "resumed worker completes the original program");
              var finalPose = solver.forward(robot.snapshot().setpointPositions.toArray());
              near(finalPose.x, goal.x, "program resume reaches its original geometric endpoint", 1e-7);
              near(finalPose.y, goal.y, "program resume reaches its original geometric endpoint in Y", 1e-7);
              var terminalEvents = 0, restores = 0;
              for (event in motion.firedEvents()) {
                if (event.cause == RobotKitRuntimeConstants.RK_EVENT_RESUME_RESTORE) restores++;
                if (event.cause == RobotKitRuntimeConstants.RK_EVENT_SCHEDULED) {
                  if (event.value is Digital(enabled)) {
                    if (!enabled) terminalEvents++;
                  }
                }
              }
              // The terminal SetOutput(Keep) already owns the channel at an
              // endpoint hold. It must not restore the earlier active-path latch.
              check(terminalEvents == 1 && restores == (emptyEndpointSuffix ? 0 : 1),
                'resumed program retains terminal/process ownership: endpoint=$endpoint scheduled=$terminalEvents restores=$restores');
              println("PROGRAM_PATH_CONTROL " + Json.print(PublishedSourceExport.obj([
                new JsonField("shaped", JsonValue.Bool(shaped)),
                new JsonField("endpoint", JsonValue.Bool(endpoint)),
                new JsonField("rapidRequests", JsonValue.Bool(rapidRequests)),
                new JsonField("movingOverride", JsonValue.Bool(movingOverride)),
                new JsonField("shapingOwner",
                  JsonValue.Text(shaped ? (nativeShaper == null ? "joint-zv" : "scalar-" + nativeShaper) : "none")),
                new JsonField("curved", JsonValue.Bool(curve != null)),
                new JsonField("curveConfigSha256",
                  curve == null ? JsonValue.Null : JsonValue.Text(curve.configSha256)),
                new JsonField("requestOffsetMs", JsonValue.Integer(Int64.ofInt(requestOffsetMs))),
                new JsonField("requestOnArc", JsonValue.Bool(requestOnArc)),
                new JsonField("requestAnchorMs", JsonValue.Integer(Int64.ofInt(requestAnchorMs))),
                new JsonField("requestAnchorPosition", PublishedSourceExport.floats(requestAnchorPosition)),
                new JsonField("postOverrideMs", JsonValue.Integer(Int64.ofInt(postOverrideTicks))),
                new JsonField("terminalPosition", PublishedSourceExport.floats([goal.x, goal.y, goal.z])),
                new JsonField("fixture", fixtureDescription),
                new JsonField("requestPhase", JsonValue.Integer(Int64.ofInt(requestPhase))),
                new JsonField("resumeFeedOverride", JsonValue.Number(resumeFeed)),
                new JsonField("starvation", JsonValue.Bool(starvation)),
                new JsonField("hostUpdateSeconds", JsonValue.Number(hostTicks * 0.001)),
                new JsonField("publicationSeconds",
                  compiler.maximumPathPlanSeconds == null
                  ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
                new JsonField("overrideRequestWallSeconds", JsonValue.Number(overrideRequestWallSeconds)),
                new JsonField("holdRequestWallSeconds", JsonValue.Number(holdRequestWallSeconds)),
                new JsonField("timeToHeldSeconds",
                  starvation ? JsonValue.Null : JsonValue.Number((heldTick - requestTick) * 0.001)),
                new JsonField("starvationProgramToHeldSeconds",
                  starvation ? JsonValue.Number((heldTick - programStartTick) * 0.001) : JsonValue.Null),
                new JsonField("completionChecked", JsonValue.Bool(true)),
                new JsonField("cycleSeconds", JsonValue.Number((tick - programStartTick) * 0.001)),
                new JsonField("ownerPeriodSeconds", JsonValue.Number(0.001))
              ])));
              check(motion.shutdownPlanning() == 0, "path-control worker retires before simulation teardown");
            } catch (error:Exception) {
              motion.shutdownPlanning();
              harness.dispose();
              throw error;
            }
            harness.dispose();
          }
        }
      }
    }
  }
}

/** Observe successfully submitted publications without replacing the transport
 * or inferring device latency from host-side source replacement callbacks.
 */
private class PublicationObservingRobot extends SimulatedRobot {
  public var publicationObserver:Null<(ExecutionPlanSubmission) -> Void>;

  override public function submit(command:RobotCommand):Void {
    super.submit(command);
    if (command is ExecutionPlan(plan)) {
      var observer = publicationObserver;
      if (observer != null) observer(plan);
    }
  }
}

/** Exact diagnostic capture of the accepted executor publication boundary. */
private class PublishedSourceExport {
  public static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  public static function floats(values:Array<Float>):JsonValue return JsonValue.List([for (value in values)
    JsonValue.Number(value)]);

  public static function nullableFloat(value:Null<Float>):JsonValue return value == null
    ? JsonValue.Null : JsonValue.Number(value);

  public static function describeGeometry(path:motionkit.path.GeometricPath):JsonValue {
    return JsonValue.List([for (piece in path.primitives) switch piece.kind() {
      case Line:
        var a = piece.pointAt(0), b = piece.pointAt(piece.length());
        obj([
          new JsonField("kind", JsonValue.Text("line")),
          new JsonField("start", floats([a.x, a.y])),
          new JsonField("end", floats([b.x, b.y]))
        ]);
      case Arc:
        var arc = cast(piece, motionkit.path.ArcSegment);
        obj([
          new JsonField("kind", JsonValue.Text("arc")),
          new JsonField("center", floats([arc.center.x, arc.center.y])),
          new JsonField("radius", JsonValue.Number(arc.radius)),
          new JsonField("startAngle", JsonValue.Number(arc.startAngle)),
          new JsonField("sweepAngle", JsonValue.Number(arc.sweepAngle))
        ]);
      default:
        throw "Router authored export requires lines and XY arcs";
    }]);
  }

  public static function capture(plan:ExecutionPlanSubmission):JsonValue {
    var clock = plan.pathClock;
    if (clock == null || clock.restartFromHeld || Int64.compare(plan.replaceAfterPlanId,
      Int64.ofInt(0)) != 0) {
      throw "Nominal source export needs an ordinary published-clock window";
    }
    return obj([new JsonField("planId", JsonValue.Text(Int64.toStr(plan.planId))),
      new JsonField("modelRevision", JsonValue.Text(Int64.toStr(plan.modelRevision))),
      new JsonField("calibrationRevision", JsonValue.Text(Int64.toStr(plan.calibrationRevision))),
      new JsonField("endsAtRest", JsonValue.Bool(plan.endsAtRest)),
      new JsonField("startPosition", floats(plan.startPosition.toArray())),
      new JsonField("startVelocity", floats(plan.startVelocity.toArray())),
      new JsonField("startAcceleration", floats(plan.startAcceleration.toArray())),
      new JsonField("positionTolerances", floats(plan.positionTolerances.toArray())),
      new JsonField("velocityTolerances", floats(plan.velocityTolerances.toArray())),
      new JsonField("accelerationTolerances", floats(plan.accelerationTolerances.toArray())),
      new JsonField("clock", obj([
        new JsonField("widthPeriods", JsonValue.Integer(Int64.ofInt(clock.widthPeriods))),
        new JsonField("primaryDurationNs", JsonValue.Text(Int64.toStr(clock.primaryDurationNs))),
        new JsonField("margin", JsonValue.Number(clock.derivativeMargin))
      ])),
      new JsonField("segments", JsonValue.List([for (segment in plan.segments) obj([
        new JsonField("startNs", JsonValue.Text(Int64.toStr(segment.timeFromStartNs))),
        new JsonField("durationNs", JsonValue.Text(Int64.toStr(segment.durationNs))),
        new JsonField("coefficients", JsonValue.List([for (row in segment.coefficients) floats(row)]))
      ])])),
      new JsonField("events", JsonValue.List([for (event in plan.events)
      obj([new JsonField("timeNs", JsonValue.Text(Int64.toStr(event.timeNs))),
      new JsonField("channel", JsonValue.Text(event.channel)),
      new JsonField("holdPolicy", JsonValue.Integer(Int64.ofInt(event.holdPolicy.getIndex()))),
      new JsonField("value", switch event.value {
        case Digital(value):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(value ? 1 : 0))),
            new JsonField("analog", JsonValue.Number(0.0)),
            new JsonField("command", JsonValue.Text("")),
            new JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Analog(value):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(2))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            new JsonField("analog", JsonValue.Number(value)),
            new JsonField("command", JsonValue.Text("")),
            new JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Process(command, argument):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(3))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            new JsonField("analog", JsonValue.Number(0.0)),
            new JsonField("command", JsonValue.Text(command)),
            new JsonField("argument", JsonValue.Number(argument))
          ]);
      })])]))]);
  }
}
