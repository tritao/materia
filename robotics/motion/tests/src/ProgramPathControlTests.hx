import RobotKitRuntime;
import TrajectoryCore;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.SessionState;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.testing.RouterContourFixture;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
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
    final exportDirectory = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_EXPORT");
    final curveConfig = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_CURVED_CONFIG");
    final curve = curveConfig == null ? null : RouterControlFixture(curveConfig);
    final requestOnArc = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_ARC_REQUEST") == "1";
    if (requestOnArc && curve == null) throw "Arc request needs the curved router fixture";
    var nativeShaper = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_NATIVE_SHAPER");
    if (curve != null) nativeShaper = curve.shapeKind == "none" ? null : curve.shapeKind;
    if (nativeShaper != null
      && nativeShaper != "zv" && nativeShaper != "zvd") {
      throw "Native path-control shaper must be zv or zvd";
    }
    var requestOffsetMs = curve == null ? 0 : 1500;
    final requestOffset = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_START_MS");
    if (requestOffset != null) {
      final parsed = (switch Int.parse(requestOffset.trim()) {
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
    final resumeFeedText = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_RESUME_FEED");
    if (resumeFeedText != null) {
      final parsed = Float.parse(resumeFeedText.trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(parsed) || parsed <= 0 || parsed > 1) throw "Path-control resume feed must be in (0,1]";
      resumeFeed = parsed;
    }
    var postOverrideTicks = 20;
    final postOverride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_POST_OVERRIDE_MS");
    if (postOverride != null) {
      final parsed = (switch Int.parse(postOverride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 0 || parsed > 100) throw "Post-override hold delay must be 0–100 owner ticks";
      postOverrideTicks = parsed;
    }
    final starvation = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_STARVATION") == "1";
    if (curve != null && starvation) throw "Curved history fixture does not select withheld-window starvation";
    var hostTicks = starvation ? 20 : 1;
    var phases = starvation ? [0] : [200];
    final frame = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_FRAME_MS");
    if (frame != null) {
      final parsed = (switch Int.parse(frame.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 50) throw "Path-control host update must be 1–50 owner ticks";
      hostTicks = parsed;
    }
    final stride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE_STRIDE");
    if (stride != null) {
      final parsed = (switch Int.parse(stride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 1000) throw "Path-control phase stride must be 1–1000 owner ticks";
      phases = [for (tick in 0...1001) if (tick % parsed == 0 || tick >= 995) tick];
    }
    final selectedPhase = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE");
    if (selectedPhase != null) {
      final parsed = (switch Int.parse(selectedPhase.trim()) {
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
    for (shaped in (if (curve != null) [curve.shapeKind != "none"] else if (nativeShaper == null) [false,
      true] else [true])) {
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
              ?? MachineKitRobotCompiler.compileGantry(materia.machine
              .gantry.Gantry(materia.machine.gantry.GantrySpec(80,
              80, 80)),
              0.1,
              0.4);
            if (curve == null) {
              final modelIds = [for (joint in blueprint.model.joints) joint.id];
              for (axis in blueprint.axes) {
                for (i in 0...axis.jointIds.length) {
                  final joint = blueprint.model.joints[modelIds.indexOf(axis.jointIds[i])];
                  final maximum = 10 * Math.abs(axis.jointScales[i]);
                  final source = "Synthetic published runner fixture, not a hardware rating";
                  joint.limits.setJerk(maximum, source);
                  // The binding recomputes effective caps from the mechanical snapshot.
                  // State this synthetic drive claim there as well as in its current cap.
                  joint.mechanicalLimits?.setJerk(maximum, source);
                }
              }
              final deployed = RobotRuntimeCompiler.compile(blueprint.model,
                materia.robot.profile.RobotProfile(),
                blueprint.runtime.revision,
                blueprint.runtime.calibrationRevision);
              blueprint = MotionSystemBlueprint(blueprint.model,
                deployed,
                blueprint.axes,
                blueprint.fixedTimestepSeconds);
            }
            blueprint.runtime.ownerPeriodNs = Int64.ofInt(1000000);
            blueprint.runtime.channels.push(ProcessChannelDeclaration("flow.enabled",
              ProcessEventValue.Digital(false)));
            final harness = SimulationHarness(0.001);
            final runtime = harness.simulation.addRobot(blueprint.runtime);
            if (curve != null && curve.placement.origin.any(value -> value != 0)) {
              harness.simulation.setJointPositions(0, curve.placement.origin);
              harness.step(Int64.ofInt(0));
            }
            final ids = [for (joint in blueprint.model.joints) joint.id];
            final robot = PublicationObservingRobot("program-path-control",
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
            final solver = AxisKinematics(blueprint);
            final scales = [for (_ in ids) 0.0];
            for (axis in blueprint.axes) {
              for (i in 0...axis.jointIds.length) {
                scales[ids.indexOf(axis.jointIds[i])] =
                  Math.abs(axis.jointScales[i]);
              }
            }
            final v = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
            final a = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
            final j = curve?.jerks?.copy() ?? [for (scale in scales) 10.0 * scale];
            final limits = ValidationLimits(ids.length,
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
            final loweringTolerance = curve == null ? 1e-9 : 1e-6;
            var timing = materia.motion.planner.AffinePathTiming(loweringTolerance);
            if (shaped && nativeShaper != null) {
              timing = materia.motion.planner.AffinePathTiming(loweringTolerance,
                curve == null ? null : solver.affineMap(),
                materia.motion.trajectory.InputShaper.named(nativeShaper,
                curve?.frequencyHz ?? 25,
                curve?.dampingRatio ?? 0.01).impulses);
            }
            final compiler = ProgramCompiler(solver,
              limits,
              "work",
              {
                maxVelocity: v,
                maxAcceleration: a,
                maxJerk: j,
                jerkProvenance: [for (_ in ids) curve?.jerkSource ?? "Program path-control fixture explicit jerk"],
                startTolerances: StartTolerances.uniform(ids.length, curve == null ? 1e-6 : 1e-8, 1e-6, 1e-6)
              },
              {
                timing: timing,
                cartesianResolution: curve == null ? 0.01 : 0.005,
                maxJointJump: 0.5,
                positionTolerance: curve == null ? 0.005 : 1e-6,
                orientationTolerance: curve == null ? 0.02 : 1e-6,
                perJointMaxJump: [for (scale in scales) 0.5 * scale],
                jointIds: ids,
                couplings: blueprint.model.couplings,
                controllerPeriodSeconds: 0.001
              }) {
                maximumPathPlanSeconds = (exportDirectory != null
                  || curve != null || starvation || movingOverride) ? 1.0 : 0.25,
                planCheck = materia.motion.robot.PlanCheck(blueprint.model, ids)
              };
            if (shaped
              && nativeShaper == null) {
              compiler.shapeJoints([for (_ in ids) materia.motion.trajectory.InputShaper.named("zv",
                25,
                0.01)]);
            }
            final motion = ManipulatorMotion(robot,
              compiler,
              _ -> null,
              () -> runtime.pollEvents(),
              null,
              {pathClock: materia.motion.robot.PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001)});
            try {
              final initial = [for (i in 0...ids.length) robot.snapshot().setpointPositions.get(i)];
              if (curve != null) {
                for (i in 0...3) {
                  near(initial[i],
                    curve.placement.origin[i],
                    "router initial physical pose reaches the ordinary runtime snapshot",
                    1e-12);
                }
              }
              final pose = solver.forward(initial);
              final goal = Transform3(pose.x
                + (if (curve == null) 0.04 else if (curve.placement.entry == "rapid-x") 0.3 * curve.placement.xSign
                else 0),
                pose.y,
                pose.z,
                pose.qx,
                pose.qy,
                pose.qz,
                pose.qw);
              var path:PosePath;
              var fixtureDescription:JsonValue = JsonValue.Null;
              if (curve == null) {
                path = PosePath("work",
                  [PoseLine(PoseWaypoint(pose, 0.005, 0.02),
                  PoseWaypoint(goal, 0.005, 0.02),
                  OrientationPolicy.Interpolated,
                  0.1,
                  0.01)]);
              }
              else {
                final fixture = RouterContourFixture.build(curve.placement.entry,
                  curve.placement.xOffset(),
                  curve.placement.origin[1],
                  curve.placement.xSign,
                  curve.placement.ySign,
                  curve.placement.origin[2]);
                path = fixture.path;
                fixtureDescription = PublishedSourceExport.obj([
                  JsonField("placement", curve.placement.describe()),
                  JsonField("geometry", PublishedSourceExport.describeGeometry(fixture.authored)),
                  JsonField("arcs", JsonValue.Integer(Int64.ofInt(fixture.arcs))),
                  JsonField("blends", JsonValue.Integer(Int64.ofInt(fixture.blends))),
                  JsonField("entryDistanceM", JsonValue.Number(curve.placement.entry == "rapid-x" ? 0.3 : 0.0)),
                  JsonField("planeZ", JsonValue.Number(curve.placement.origin[2]))
                ]);
              }
              final program = MotionProgram([
                MotionOp.FollowPath(path,
                  "work",
                  curve == null ? 0.01 : 40 / 60,
                  [PathEvent(0, "flow.enabled", EventValue.Digital(true), 0, HoldPolicy.RestoreOnResume)]),
                MotionOp.SetOutput("flow.enabled", EventValue.Digital(false))
              ]);
              final exported:Array<JsonValue> = [];
              if (exportDirectory
                != null) {
                robot.publicationObserver = value -> exported.push(PublishedSourceExport.capture(value));
              }
              if (starvation) {
                // Publish only the real compiler's first checked moving window and
                // model a worker delivering nothing further. Retain the generating
                // program/geometry in its source context, without a test runtime or
                // an alternate stopping implementation.
                final complete = compiler.compile(program, initial, Int64.ofInt(1));
                final blocks = complete.takeBlocks();
                final block = blocks[0];
                final first = block.plans[0];
                check(!first.endsAtRest, "starvation fixture starts on a continuous publication");
                final only = materia.motion.robot.ProgramBlock([first],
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
                motion.runCompiled(materia.motion.robot.CompiledProgram([only], []));
                final stalled = @:privateAccess motion.planner;
                if (stalled == null) throw "Starvation fixture lost its publication owner";
                @:privateAccess stalled.blocks.blocks[0].complete = false;
                @:privateAccess stalled.blocks.done = false;
                @:privateAccess motion.waitForPlanning = false;
              } else {
                motion.run(program);
              }
              check(motion.failure == null,
                'path-control program starts through ordinary bounded planning: ${motion.failure}');
              final programStartTick = tick;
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
                final referenced =
                  materia.robot.model.RobotModelCodec
                  .decode(materia.robot.model.RobotModelCodec.encode(blueprint.model));
                // Homing already completed on the ordinary fixture. This capture
                // qualifies referenced path execution, not switch-input deployment.
                referenced.switches.truncate(0);
                final binding = curve == null ? materia.robot.device.DeviceBinding.bind(referenced,
                  materia.robot.device.DeviceLayout.forActuators(referenced),
                  40000) : null;
                final bound = binding == null ? blueprint.runtime : RobotRuntimeCompiler.compile(binding.model,
                  materia.robot.profile.RobotProfile(),
                  blueprint.runtime.revision,
                  blueprint.runtime.calibrationRevision);
                final actuators = binding?.virtualActuators() ?? [];
                final sourceCycleSeconds = (tick - programStartTick) * 0.001;
                final report = PublishedSourceExport.obj([
                  JsonField("schema", JsonValue.Text("motionkit-published-source-v2")),
                  JsonField("shaped", JsonValue.Bool(shaped)),
                  JsonField("fixture", fixtureDescription),
                  JsonField("linkCount", JsonValue.Integer(Int64.ofInt(bound.linkCount))),
                  JsonField("frameCount", JsonValue.Integer(Int64.ofInt(bound.frameCount))),
                  JsonField("collisionApproximation", JsonValue.Integer(Int64.ofInt(bound.collisionApproximation))),
                  JsonField("links", JsonValue.List([for (link in bound.links) PublishedSourceExport.obj([
                    JsonField("mass", JsonValue.Number(link.mass)),
                    JsonField("centerOfMass", PublishedSourceExport.floats(link.centerOfMass)),
                    JsonField("inertiaTensor", PublishedSourceExport.floats(link.inertiaTensor))
                  ])])),
                  JsonField("ownerPeriodNs", JsonValue.Text(Int64.toStr(blueprint.runtime.ownerPeriodNs))),
                  JsonField("maximumPathPlanSeconds",
                    compiler.maximumPathPlanSeconds == null
                    ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
                  JsonField("sourceCycleSeconds", JsonValue.Number(sourceCycleSeconds)),
                  JsonField("binding", JsonValue.Text(binding == null
                    ? "Native host Cartesian executor; no actuator/device binding claimed"
                    : "DeviceBinding.bind(referenced model, DeviceLayout.forActuators(model), 40000)")),
                  JsonField("switchScope",
                    JsonValue.Text("excluded after completed homing; referenced motion only")),
                  JsonField("joints", JsonValue.List([for (joint in bound.joints) PublishedSourceExport.obj([
                    JsonField("joint", JsonValue.Integer(Int64.ofInt(joint.joint))),
                    JsonField("type", JsonValue.Integer(Int64.ofInt(joint.type))),
                    JsonField("parentLink", JsonValue.Integer(Int64.ofInt(joint.parentLink))),
                    JsonField("childLink", JsonValue.Integer(Int64.ofInt(joint.childLink))),
                    JsonField("parentFramePosition", PublishedSourceExport.floats(joint.parentFramePosition)),
                    JsonField("parentFrameRotation", PublishedSourceExport.floats(joint.parentFrameRotation)),
                    JsonField("childFramePosition", PublishedSourceExport.floats(joint.childFramePosition)),
                    JsonField("childFrameRotation", PublishedSourceExport.floats(joint.childFrameRotation)),
                    JsonField("axis", PublishedSourceExport.floats(joint.axis)),
                    JsonField("servoStiffness", JsonValue.Number(joint.servoStiffness)),
                    JsonField("servoDamping", JsonValue.Number(joint.servoDamping)),
                    JsonField("reflectedInertia", JsonValue.Number(joint.reflectedInertia)),
                    JsonField("lower", JsonValue.Number(joint.lowerLimit)),
                    JsonField("upper", JsonValue.Number(joint.upperLimit)),
                    JsonField("velocity", PublishedSourceExport.nullableFloat(joint.maxRate)),
                    JsonField("acceleration", PublishedSourceExport.nullableFloat(joint.maxAcceleration)),
                    JsonField("jerk", PublishedSourceExport.nullableFloat(joint.maxJerk))
                  ])])),
                  JsonField("couplings",
                    JsonValue.List([for (coupling in bound.couplings) PublishedSourceExport.obj([
                      JsonField("leader", JsonValue.Integer(Int64.ofInt(coupling.leader))),
                      JsonField("follower", JsonValue.Integer(Int64.ofInt(coupling.follower))),
                      JsonField("ratio", JsonValue.Number(coupling.ratio)),
                      JsonField("offset", JsonValue.Number(coupling.offset))
                    ])])),
                  JsonField("actuators", JsonValue.List([for (actuator in actuators) PublishedSourceExport.obj([
                    JsonField("id", JsonValue.Text(actuator.id)),
                    JsonField("joint", JsonValue.Integer(Int64.ofInt(actuator.jointIndex))),
                    JsonField("ratio", JsonValue.Number(actuator.ratio)),
                    JsonField("offset", JsonValue.Number(actuator.offset)),
                    JsonField("stepsPerUnit", JsonValue.Number(actuator.stepsPerUnit)),
                    JsonField("minStepTicks", JsonValue.Integer(Int64.ofInt(actuator.minStepTicks))),
                    JsonField("directionSetupTicks", JsonValue.Integer(Int64.ofInt(actuator.directionSetupTicks))),
                    JsonField("skewBound", JsonValue.Number(actuator.skewBound)),
                    JsonField("feedbackJoint", JsonValue.Integer(Int64.ofInt(actuator.feedbackJointIndex))),
                    JsonField("feedbackRatio", JsonValue.Number(actuator.feedbackRatio)),
                    JsonField("feedbackOffset", JsonValue.Number(actuator.feedbackOffset))
                  ])])),
                  JsonField("channels", JsonValue.List([PublishedSourceExport.obj([
                    JsonField("id", JsonValue.Text("flow.enabled")),
                    JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
                    JsonField("safeDigital", JsonValue.Integer(Int64.ofInt(0)))
                  ])])),
                  JsonField("plans", JsonValue.List(exported))
                ]);
                Files.createDirectory(exportDirectory).unwrap();
                final destination = exportDirectory + "/source-" + (shaped ? "shaped" : "unshaped") + ".json";
                final payload = Json.print(report, "  ") + "\n";
                Files.writeText(destination, payload).unwrap();
                println("PUBLISHED_SOURCE_EXPORT " + Json.print(PublishedSourceExport.obj([
                  JsonField("path", JsonValue.Text(destination)),
                  JsonField("sha256", JsonValue.Text(Sha256.digest(Bytes.ofString(payload)).toHex())),
                  JsonField("plans", JsonValue.Integer(Int64.ofInt(exported.length))),
                  JsonField("cycleSeconds", JsonValue.Number(sourceCycleSeconds))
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
                  final active = @:privateAccess motion.executor.plan;
                  final elapsed = @:privateAccess motion.executor.elapsedSeconds;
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
                  final position = robot.snapshot().setpointPositions;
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
              final requestAnchorMs = tick - programStartTick;
              final requestAnchorPosition = robot.snapshot().setpointPositions.toArray();
              var overrideRequestWallSeconds = 0.0;
              if (movingOverride) {
                final overrideBegan = std.time.Clock.unixTime();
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
              final requestTick = tick;
              final began = std.time.Clock.unixTime();
              if (!starvation) motion.hold();
              final holdRequestWallSeconds = std.time.Clock.unixTime() - began;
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
                final heldSource = @:privateAccess motion.executor.heldSource();
                check(heldSource != null, "near-end runner HOLD retains its physical source owner");
                if (heldSource == null) throw "Endpoint fixture lost its physical Held source";
                emptyEndpointSuffix = heldSource.plan.endsAtRest && Int64.compare(heldSource.timeNs,
                  Trajectory.nanoseconds(heldSource.plan.durationSeconds)) == 0;
                println("PROGRAM_ENDPOINT_HELD " + Json.print(PublishedSourceExport.obj([
                  JsonField("shaped", JsonValue.Bool(shaped)),
                  JsonField("emptySuffix", JsonValue.Bool(emptyEndpointSuffix)),
                  JsonField("distance", JsonValue.Number(motion.progress().pathDistance)),
                  JsonField("length", JsonValue.Number(path.length()))
                ])));
              }
              final heldTick = tick;
              final heldPositions = robot.snapshot().setpointPositions.toArray();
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
              final finalPose = solver.forward(robot.snapshot().setpointPositions.toArray());
              near(finalPose.x, goal.x, "program resume reaches its original geometric endpoint", 1e-7);
              near(finalPose.y, goal.y, "program resume reaches its original geometric endpoint in Y", 1e-7);
              var terminalEvents = 0;
              var restores = 0;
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
                JsonField("shaped", JsonValue.Bool(shaped)),
                JsonField("endpoint", JsonValue.Bool(endpoint)),
                JsonField("rapidRequests", JsonValue.Bool(rapidRequests)),
                JsonField("movingOverride", JsonValue.Bool(movingOverride)),
                JsonField("shapingOwner",
                  JsonValue.Text(if (shaped)(if (nativeShaper == null) "joint-zv" else "scalar-" + nativeShaper)
                  else "none")),
                JsonField("curved", JsonValue.Bool(curve != null)),
                JsonField("curveConfigSha256",
                  curve == null ? JsonValue.Null : JsonValue.Text(curve.configSha256)),
                JsonField("requestOffsetMs", JsonValue.Integer(Int64.ofInt(requestOffsetMs))),
                JsonField("requestOnArc", JsonValue.Bool(requestOnArc)),
                JsonField("requestAnchorMs", JsonValue.Integer(Int64.ofInt(requestAnchorMs))),
                JsonField("requestAnchorPosition", PublishedSourceExport.floats(requestAnchorPosition)),
                JsonField("postOverrideMs", JsonValue.Integer(Int64.ofInt(postOverrideTicks))),
                JsonField("terminalPosition", PublishedSourceExport.floats([goal.x, goal.y, goal.z])),
                JsonField("fixture", fixtureDescription),
                JsonField("requestPhase", JsonValue.Integer(Int64.ofInt(requestPhase))),
                JsonField("resumeFeedOverride", JsonValue.Number(resumeFeed)),
                JsonField("starvation", JsonValue.Bool(starvation)),
                JsonField("hostUpdateSeconds", JsonValue.Number(hostTicks * 0.001)),
                JsonField("publicationSeconds",
                  compiler.maximumPathPlanSeconds == null
                  ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
                JsonField("overrideRequestWallSeconds", JsonValue.Number(overrideRequestWallSeconds)),
                JsonField("holdRequestWallSeconds", JsonValue.Number(holdRequestWallSeconds)),
                JsonField("timeToHeldSeconds",
                  starvation ? JsonValue.Null : JsonValue.Number((heldTick - requestTick) * 0.001)),
                JsonField("starvationProgramToHeldSeconds",
                  starvation ? JsonValue.Number((heldTick - programStartTick) * 0.001) : JsonValue.Null),
                JsonField("completionChecked", JsonValue.Bool(true)),
                JsonField("cycleSeconds", JsonValue.Number((tick - programStartTick) * 0.001)),
                JsonField("ownerPeriodSeconds", JsonValue.Number(0.001))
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
      final observer = publicationObserver;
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

  public static function describeGeometry(path:materia.motion.path.GeometricPath):JsonValue {
    return JsonValue.List([for (piece in path.primitives) switch piece.kind() {
      case Line:
        final a = piece.pointAt(0), b = piece.pointAt(piece.length());
        obj([
          JsonField("kind", JsonValue.Text("line")),
          JsonField("start", floats([a.x, a.y])),
          JsonField("end", floats([b.x, b.y]))
        ]);
      case Arc:
        final arc = cast(piece, materia.motion.path.ArcSegment);
        obj([
          JsonField("kind", JsonValue.Text("arc")),
          JsonField("center", floats([arc.center.x, arc.center.y])),
          JsonField("radius", JsonValue.Number(arc.radius)),
          JsonField("startAngle", JsonValue.Number(arc.startAngle)),
          JsonField("sweepAngle", JsonValue.Number(arc.sweepAngle))
        ]);
      default:
        throw "Router authored export requires lines and XY arcs";
    }]);
  }

  public static function capture(plan:ExecutionPlanSubmission):JsonValue {
    final clock = plan.pathClock;
    if (clock == null || clock.restartFromHeld || Int64.compare(plan.replaceAfterPlanId,
      Int64.ofInt(0)) != 0) {
      throw "Nominal source export needs an ordinary published-clock window";
    }
    return obj([JsonField("planId", JsonValue.Text(Int64.toStr(plan.planId))),
      JsonField("modelRevision", JsonValue.Text(Int64.toStr(plan.modelRevision))),
      JsonField("calibrationRevision", JsonValue.Text(Int64.toStr(plan.calibrationRevision))),
      JsonField("endsAtRest", JsonValue.Bool(plan.endsAtRest)),
      JsonField("startPosition", floats(plan.startPosition.toArray())),
      JsonField("startVelocity", floats(plan.startVelocity.toArray())),
      JsonField("startAcceleration", floats(plan.startAcceleration.toArray())),
      JsonField("positionTolerances", floats(plan.positionTolerances.toArray())),
      JsonField("velocityTolerances", floats(plan.velocityTolerances.toArray())),
      JsonField("accelerationTolerances", floats(plan.accelerationTolerances.toArray())),
      JsonField("clock", obj([
        JsonField("widthPeriods", JsonValue.Integer(Int64.ofInt(clock.widthPeriods))),
        JsonField("primaryDurationNs", JsonValue.Text(Int64.toStr(clock.primaryDurationNs))),
        JsonField("margin", JsonValue.Number(clock.derivativeMargin))
      ])),
      JsonField("segments", JsonValue.List([for (segment in plan.segments) obj([
        JsonField("startNs", JsonValue.Text(Int64.toStr(segment.timeFromStartNs))),
        JsonField("durationNs", JsonValue.Text(Int64.toStr(segment.durationNs))),
        JsonField("coefficients", JsonValue.List([for (row in segment.coefficients) floats(row)]))
      ])])),
      JsonField("events", JsonValue.List([for (event in plan.events)
      obj([JsonField("timeNs", JsonValue.Text(Int64.toStr(event.timeNs))),
      JsonField("channel", JsonValue.Text(event.channel)),
      JsonField("holdPolicy", JsonValue.Integer(Int64.ofInt(event.holdPolicy.getIndex()))),
      JsonField("value", switch event.value {
        case Digital(value):
          obj([
            JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
            JsonField("digital", JsonValue.Integer(Int64.ofInt(value ? 1 : 0))),
            JsonField("analog", JsonValue.Number(0.0)),
            JsonField("command", JsonValue.Text("")),
            JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Analog(value):
          obj([
            JsonField("kind", JsonValue.Integer(Int64.ofInt(2))),
            JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            JsonField("analog", JsonValue.Number(value)),
            JsonField("command", JsonValue.Text("")),
            JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Process(command, argument):
          obj([
            JsonField("kind", JsonValue.Integer(Int64.ofInt(3))),
            JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            JsonField("analog", JsonValue.Number(0.0)),
            JsonField("command", JsonValue.Text(command)),
            JsonField("argument", JsonValue.Number(argument))
          ]);
      })])]))]);
  }
}
