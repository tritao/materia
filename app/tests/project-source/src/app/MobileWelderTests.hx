package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.process.SimulatedMobilePower;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.WeldingArtifact;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionWelding;
import materia.process.session.WeldBeads;
import materia.robot.mobile.Twist2;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillStatus;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.collections.ReadonlyArray;

/** The CAD mobile welding carrier loads and moves unchanged on both native backends. */
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim
  .runtime.SimulationRuntime) @:access(materia.process
  .session.MissionPlayer) @:access(materia.process.session.MissionWelding) @:access(materia.process
  .session.MissionEnergyTransfer) @:access(materia.process
  .skill.FindContactWork) @:access(materia.process.ProbePosePlanner) @:access(materia.process.ContactProbeRunner) @:access(materia.process
  .perception.ContactRegistrationSequence) @:access(materia.process
  .simulation.SimulatedWelder) @:access(materia.machine.control.power.BatterySimulator) class MobileWelderTests {
  static function torch(mission:MissionPlayer):MissionWelding {
    final welding = mission.welding;
    if (welding == null) throw "The mobile welding mission has no torch";
    return welding;
  }

  /** Derive a physical normal contact from authored CAD without running the expensive probe selector. */
  public static function runWireClearance(root:String):Void {
    final generated = RobotWelderSceneFixture.loadMobileMission();
    final authored:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.DETERMINISTIC);
    defer {
      simulation.clear();
      session.dispose();
    }
    if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
      throw Present.of(simulation.error);
    }
    final mission:MissionPlayer = Present.of(materia.process.session.MissionSessionProvider.player(simulation));
    while (mission.stepIndex == 0 && Present.of(simulation.activeSession()).simulationTime() < 60) {
      simulation.step();
      if (mission.failure != null) throw mission.failure;
    }
    if (mission.stepIndex != 1) throw "Wire-clearance replay did not reach the parking station";
    Present.of(simulation.activeSession()).stop();
    final physics:materia.robot.simulation.Simulation = Present.of(simulation.simulation);
    final base = physics.linkPose(mission.robotIndex, 0);
    final before = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(base.position),
      materia.spatial.Quat.fromArray(base.rotation));
    final shifted = before.compose(materia.spatial.Transform3.from(materia.spatial.Vec3(0.012, -0.009, 0),
      materia.spatial.Quat.fromRollPitchYaw(0, 0, 0.025)));
    physics.placeRobotBase(mission.robotIndex, shifted.translation().toArray(), shifted.rotation().toArray());
    mission.robot.robot.stop(materia.robot.core.StopMode.Normal);
    final job:materia.project.SceneContactRegistration.SceneContactWork = Present.of(authored.steps[1].contactWork);
    final factory = torch(mission).makeRegistration;
    final registration = factory(job);
    final planner = registration.probe.planner;
    final analytic = materia.motion.robot.EaikKinematics(planner.arm);
    final seed = [
      0.6676030989851316,
      -0.21797454761040297,
      -0.9093220264586326,
      -1.3662865416110088,
      -0.7644976321991027,
      2.464939730522297
    ];
    final seedPose = planner.arm.tcpPose(seed);
    final nominal = job.nominal;
    final workPose = materia.spatial.Transform3.from(materia.spatial.Vec3(nominal.x, nominal.y, nominal.z),
      materia.spatial.Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw));
    final rootInverse = shifted.inverse();
    var selected:Null<Array<Float>> = null;
    var nearest = Math.POSITIVE_INFINITY;
    var selectedMember:Null<String> = null;
    // Select by the authored face and reach alone, independently of the verdict under test.
    // The old posture is only an IK seed; the contact point follows current CAD and the moved base.
    for (face in job.faces) {
      if (face.target) {
        final outward = workPose.rotation().rotate(materia.spatial.Vec3.fromArray(face.normal));
        final worldPoint = workPose.transformPointVec(materia.spatial.Vec3.fromArray(face.centre))
          .sub(outward.scale(job.measurementError));
        final point = rootInverse.transformPointVec(worldPoint);
        final normal = rootInverse.rotation().rotate(outward);
        final rotation = materia.process.ProbePosePlanner.orientations(normal, seedPose.rotation(), 1)[0];
        final candidate = analytic.solvePose(materia.spatial.Transform3.fromArrays(point.toArray(), rotation.toArray()),
          seed,
          materia.motion.kinematics.IkTolerance(job.measurementError / 2, 1e-5));
        final distance = point.sub(seedPose.translation()).norm();
        if (candidate != null && distance < nearest) {
          selected = candidate;
          selectedMember = face.member;
          nearest = distance;
        }
      }
    }
    if (selected == null
      || selectedMember == null) {
      throw "The authored grounded work has no reachable normal contact posture";
    }
    final q = selected;
    final indices = planner.arm.jointIndices();
    final snapshot = mission.robot.robot.snapshot();
    final positions = [for (index in 0...snapshot.positions.length) snapshot.positions.get(index)];
    for (index in 0...indices.length) positions[indices[index]] = q[index];
    physics.setJointPositions(mission.robotIndex, positions);
    mission.robot.robot.submit(materia.robot.core.RobotCommand.JointTargets([for (index in 0...indices.length)
      materia.robot.core.JointTarget.position(indices[index], q[index])],
      null));
    // Step physics and its sensor observers directly; do not start the pending findWork skill.
    for (_ in 0...200) Present.of(simulation.activeSession()).step();
    final wire = planner.wire;
    if (wire == null) throw "Wire-clearance replay lacks the described CAD wire";
    final tip = planner.arm.tcpPose(q).translation();
    final welder:materia.process.simulation.SimulatedWelder =
      Present.of(materia.process.session.SimulatedToolsSessionProvider.welder(simulation));
    final tool = physics.linkPose(mission.robotIndex, welder.linkIndex);
    final actualWorld = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(tool.position),
      materia.spatial.Quat.fromArray(tool.rotation))
      .transformPointVec(materia.spatial.Vec3.fromArray(welder.tipPosition));
    final rootBody = physics.linkPose(mission.robotIndex, 0);
    final rootPose = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(rootBody.position),
      materia.spatial.Quat.fromArray(rootBody.rotation));
    final actual = rootPose.inverse().transformPointVec(actualWorld);
    final clearance = planner.clearance;
    if (clearance == null) throw "The wire fixture lost its shared clearance world";
    final wireGap = clearance.distanceBetween(q, materia.process.ProbeWire.NAME, selectedMember);
    final diagnostic = {
      wireGap: wireGap,
      workMember: selectedMember,
      joints: q,
      tip: tip.toArray(),
      actualSensorTip: actual.toArray(),
      sensorFkError: tip.sub(actual).norm(),
      touch: welder.reading().touch,
      groundDistance: welder.work.distance(actualWorld.x, actualWorld.y, actualWorld.z),
      wireObject: wire.object,
      clearance: planner.violation(q)
    };
    final diagnosticDirectory = root + "/app/build";
    if (!std.fs.Files.metadata(diagnosticDirectory).isOk())
      std.fs.Files.createDirectory(diagnosticDirectory).unwrap();
    std.fs.Files.writeText(diagnosticDirectory + "/p3-wire-posture.json",
      materia.project.CanonicalJson.write(diagnostic)).unwrap();
    if (!welder.reading().touch || tip.sub(actual).norm() > 0.0001 || wireGap >= 0 || planner.violation(q)
      == null) {
      throw "The CAD-derived physical wire-contact posture must be rejected by the matching CAD wire envelope";
    }
    println('mobile wire-clearance posture: ${tip.sub(actual).norm()} m sensor/FK error; wire gap $wireGap m; physical touch rejected');
  }
  /** Contacts must recover a parked work frame while wheel odometry retains its pre-jump estimate. */
  public static function runRegistration(_root:String,
      boundary:Bool = false,
      voltageCutoff:Bool = false,
      ?onlyBackend:Int):Void {
    final generated = RobotWelderSceneFixture.loadMobileMission();
    final authored:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    if (authored.steps[1].kind != "findWork") throw "Mobile mission lacks contact registration after parking";
    final job:materia.project.SceneContactRegistration.SceneContactWork = Present.of(authored.steps[1].contactWork);
    generated.missions = [{steps: authored.steps.slice(0, 3)}];
    final backends:Array<Int> = onlyBackend == null ? [
      ApplicationSimulation.DETERMINISTIC,
      ApplicationSimulation.MUJOCO
    ] : [onlyBackend];
    for (backend in backends) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      try {
        if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
          throw Present.of(simulation.error);
        }
        final mission:MissionPlayer = Present.of(materia.process.session.MissionSessionProvider.player(simulation));
        final torches = [for (tool in mission.project.robotTools()) if (tool.kind == "torch") tool];
        if (torches.length != 1) throw 'Contact registration needs one torch, found ${torches.length}';
        final torchChannel = torches[0].channel;
        final physics:materia.robot.simulation.Simulation = Present.of(simulation.simulation);
        var injected = false;
        var cutoffInjected = false;
        var cutoffAt = 0.0;
        var touchEpisodes = 0;
        var touching = false;
        var probeProgress = "";
        var worstTipError = 0.0;
        final welder:materia.process.simulation.SimulatedWelder =
          Present.of(materia.process.session.SimulatedToolsSessionProvider.welder(simulation));
        // Calibrated stopping can make near-singular probe branches slower than the requested recipe.
        while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < 1200
          && (!cutoffInjected || Present.of(simulation.activeSession()).simulationTime() < cutoffAt + 60)) {
          if (mission.stepIndex == 1 && !injected) {
            final base = physics.linkPose(mission.robotIndex, 0);
            final old = materia.spatial.Transform3.from(materia.spatial.Vec3(base.position[0], base.position[1],
              base.position[2]),
              materia.spatial.Quat.fromArray(base.rotation));
            final error =
              materia.spatial.Transform3
              .from(materia.spatial.Vec3(if (boundary) 0.020 else if (voltageCutoff) 0.006 else 0.012,
              if (boundary) -0.020 else if (voltageCutoff) -0.007 else -0.009,
              0),
              materia.spatial.Quat.fromRollPitchYaw(0,
              0,
              if (boundary) 2 * Math.PI / 180 else if (voltageCutoff) 0.75 * Math.PI / 180 else 0.025));
            final shifted = old.compose(error);
            physics.placeRobotBase(mission.robotIndex, shifted.translation().toArray(), shifted.rotation().toArray());
            // placeRobotBase applies on the next owner tick. Publish the displaced plant before planning its clearance world.
            Present.of(simulation.activeSession()).step();
            injected = true;
            println('mobile contact registration ($backend): injected ${boundary ? "20 mm/2 degree boundary" : "parking error"}');
          }
          simulation.step();
          final failure = mission.failure;
          if (failure != null) {
            if (voltageCutoff
              && cutoffInjected && failure.contains("the arc could not be held in 3 restarts")) {
              break;
            }
            throw 'Mobile contact registration ($backend) failed: $failure';
          }
          final weldStep = mission.weldingStep();
          if (weldStep >= 0 && welder.reading().arc) {
            if (voltageCutoff && !cutoffInjected) {
              final powerMember = materia.process.session.MissionSessionProvider.power(simulation);
              if (powerMember == null) throw "Voltage-cutoff scenario has no CAD pack model";
              final power = cast(powerMember, SimulatedMobilePower);
              // Inject a pack-state fault after strike. Its open-circuit voltage lies
              // halfway between the CAD empty voltage and cutoff, with energy still stored.
              power.battery.chargeFraction = 0.5 * (power.profile.cutoffVoltage
                - power.profile.emptyVoltage) / (power.profile.fullVoltage - power.profile.emptyVoltage);
              cutoffInjected = true;
              cutoffAt = Present.of(simulation.activeSession()).simulationTime();
            }
            final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(authored.steps[weldStep]));
            final live = mission.assemblyParts.get("project:" + job.frame).pose();
            final work = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(live.position),
              materia.spatial.Quat.fromArray(live.rotation));
            final tip = mission.toolContact(torchChannel);
            var nearest = Math.POSITIVE_INFINITY;
            for (segment in weld.path) {
              final a = work.transformPointVec(materia.spatial.Vec3.fromArray(segment.start.position));
              final b = work.transformPointVec(materia.spatial.Vec3.fromArray(segment.stop.position));
              final edge = b.sub(a);
              final relative = tip.sub(a);
              final square = edge.dot(edge);
              final along = square <= 1e-18 ? 0.0 : Math.max(0.0, Math.min(1.0, relative.dot(edge) / square));
              nearest = Math.min(nearest, tip.sub(a.add(edge.scale(along))).norm());
            }
            worstTipError = Math.max(worstTipError, nearest);
          }
          if (mission.stepIndex == 1) {
            final activeSkill = mission.runner.activeSkill();
            final finding:Null<materia.process.skill.FindContactWork> =
              (activeSkill is materia.process.skill.FindContactWork)
              ? cast(activeSkill, materia.process.skill.FindContactWork) : null;
            final registration = finding?.runner;
            if (registration != null) {
              final sequence = registration.sequence;
              final progress = '${sequence.normals.length + 1}/${sequence.index + 1} ${registration.probe.phase}';
              if (progress != probeProgress) {
                probeProgress = progress;
                final search = registration.probe.search;
                final speed = search == null ? "" : ' at ${search.search.speed} m/s';
                println('mobile contact registration ($backend): probe $progress at ${Present.of(simulation.activeSession()).simulationTime()} s$speed');
                if (boundary && registration.probe.contact != null && sequence.activeStage() != null) {
                  final stage:materia.process.perception.ContactRegistrationSequence.ContactRegistrationStage =
                    Present.of(sequence.activeStage());
                  final body = physics.linkPose(mission.robotIndex, 0);
                  final observedRoot = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(body.position),
                    materia.spatial.Quat.fromArray(body.rotation));
                  final live = mission.assemblyParts.get("project:" + job.frame).pose();
                  final actualWork = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(live.position),
                    materia.spatial.Quat.fromArray(live.rotation));
                  final point =
                    actualWork.inverse()
                    .transformPointVec(observedRoot.transformPointVec(Present.of(registration.probe.contact)));
                  println('mobile boundary contact: ${point.toArray().join(",")}; plane residual ${stage.normal.dot(point) - stage.offset} m');
                }
              }
            }
            final reading = welder.reading();
            if (reading.arc) throw "Contact registration establishes an arc";
            if (reading.touch && registration != null && '${registration.probe.phase}' == "Approaching") {
              final snapshot = mission.robot.robot.snapshot();
              final planner = registration.probe.planner;
              final joints = [for (index in planner.arm.jointIndices()) snapshot.positions.get(index)];
              final body = physics.linkPose(mission.robotIndex, 0);
              final rootPose = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(body.position),
                materia.spatial.Quat.fromArray(body.rotation));
              final expectedTip = rootPose.transformPointVec(planner.arm.tcpPose(joints).translation());
              final error = expectedTip.sub(mission.toolContact(torchChannel)).norm();
              throw 'Unexpected wire touch during checked air approach: FK error $error m, clearance ${materia.project.CanonicalJson.write(planner.violation(joints))}, joints ${joints.join(",")}';
            }
            if (reading.touch && !touching) {
              touchEpisodes++;
              println('mobile contact registration ($backend): touch $touchEpisodes at ${Present.of(simulation.activeSession()).simulationTime()} s');
            }
            touching = reading.touch;
          }
        }
        if (voltageCutoff) {
          final powerMember = materia.process.session.MissionSessionProvider.power(simulation);
          final power:Null<SimulatedMobilePower> = powerMember == null ? null : cast(powerMember, SimulatedMobilePower);
          final state = power?.batteryState();
          final failure = mission.failure;
          if (!cutoffInjected || touchEpisodes != 12 || power == null
            || state == null || failure == null || !failure.contains("the arc could not be held in 3 restarts")
            || state.voltageVolts >= power.profile.cutoffVoltage
            || state.remainingEnergyWattHours == null || state.remainingEnergyWattHours <= 0
            || power.battery.supplyAvailable || welder.supplyReady || welder.reading().arc || welder.reading().powerW
            > 0) {
            throw 'Mobile voltage cutoff ($backend) did not shut down the established arc and report its restart failure';
          }
          println('mobile voltage cutoff ($backend): ${state.voltageVolts} V, '
            + '${state.remainingEnergyWattHours} Wh remaining; arc off, restart failure observed');
          simulation.clear();
          session.dispose();
          continue;
        }
        final registration = mission.registeredWork.get(job.frame);
        final measuredWorld:Null<materia.spatial.Transform3> = registration?.world;
        if (!injected || !mission.finished || measuredWorld == null || registration == null
          || registration.measurements.length != 6 || !registration.envelope.containsWorkFrame(registration.rootWork)) {
          throw "Mobile contact registration did not retain its accepted pose, bounds and six typed observations";
        }
        final base = physics.linkPose(mission.robotIndex, 0);
        final baseFrame = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(base.position),
          materia.spatial.Quat.fromArray(base.rotation));
        final live = mission.assemblyParts.get("project:" + job.frame).pose();
        final actualWorld = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(live.position),
          materia.spatial.Quat.fromArray(live.rotation));
        final estimated = cast(Present.of(mission.wheels),
          materia.robot.localization.WheelOdometryLocalization).state();
        if (estimated == null || Math.sqrt(Math.pow(estimated.pose.x - baseFrame.translation().x,
          2) + Math.pow(estimated.pose.y - baseFrame.translation().y,
          2)) < 0.008) {
          throw "Injected parking error was handed to wheel localization";
        }
        if (touchEpisodes
          != 12) {
          throw 'Registration needs six coarse/fine contact pairs, saw $touchEpisodes touch episodes';
        }
        var error = 0.0;
        // Registration and welding share the wheel map gauge. Compare the
        // resulting arm-root geometry with the independently observed plant,
        // rather than comparing two map anchors after an injected parking error.
        final measuredRoot =
          materia.robot.spatial.SpatialOps.fromPose2(estimated.pose).inverse().compose(measuredWorld);
        final actualRoot = baseFrame.inverse().compose(actualWorld);
        final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(authored.steps[2]));
        for (segment in weld.path) {
          for (pose in [segment.start, segment.stop]) {
            final point = materia.spatial.Vec3.fromArray(pose.position);
            error = Math.max(error,
              measuredRoot.transformPointVec(point).sub(actualRoot.transformPointVec(point)).norm());
          }
        }
        if (error > 0.0001) throw 'Mobile measured work frame misses the real seam by $error m';
        if (worstTipError > 0.0015) throw 'Registered weld tip misses the real seam by $worstTipError m';
        final beads:WeldBeads = Present.of(materia.process.session.MissionSessionProvider.beads(simulation));
        for (entry in beads.beads) {
          if (Math.abs(entry.bead.meanLeg(0.3, 0.7) - entry.weld.legSize) > 0.0005
            || entry.bead.gaps() > 0) {
            throw "Registered mobile weld has a wrong leg or gap";
          }
        }
        println('mobile contact registration ($backend): $touchEpisodes touch episodes, '
          + '${error * 1000} mm seam-frame error, ${worstTipError * 1000} mm tip error; first weld passes');
      } catch (error:Exception) {
        simulation.clear();
        session.dispose();
        throw error;
      }
      simulation.clear();
      session.dispose();
    }
  }
  static function execute(simulation:ApplicationSimulation, mission:MissionPlayer, skill:Skill):Void {
    skill.start();
    final limit = Present.of(simulation.activeSession()).simulationTime() + 20;
    while ((switch (skill.status()) {
      case Running: true;
      default: false;
    }) && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      skill.update(mission.robot.robot.snapshot(), simulation.timestep);
    }
    if (!(switch (skill.status()) {
      case Succeeded: true;
      default: false;
    })) {
      throw 'Joint owner handoff failed: ${skill.status()}';
    }
  }

  /** A cached joint runner must reacquire its start after another motion owner moves the arm. */
  public static function runJointHandoff(_root:String):Void {
    final generated = RobotWelderSceneFixture.loadMobile();
    final tool = Present.of(generated.robotTools)[0];
    final first:materia.project.SceneArtifact.SceneArtifactMissionStep = {
      kind: "moveJoints",
      at: tool.contact,
      joints: [{joint: "robot/arm/j1", position: 0.2}]
    };
    generated.missions = [{steps: [first]}];
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final physical = session.projectPhysical;
      if (physical == null) throw "Mobile weld scene lost its physical component properties";
      var declaredPack = false;
      for (part in physical.parts) {
        if (part.physicalMassDeclared == true
          && part.physicalMassKg != null && Math.abs(part.physicalMassKg - 230.0) < 1e-9
          && part.physicalInertiaKgM2 != null && part.physicalInertiaKgM2.length == 9 && part.physicalInertiaKgM2[0] > 0
          && part.physicalInertiaKgM2[4] > 0 && part.physicalInertiaKgM2[8] > 0) {
          declaredPack = true;
        }
      }
      if (!declaredPack)
        throw "The mobile scene did not carry the pack's declared mass and CAD inertia into runtime physics";
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw Present.of(simulation.error);
      }
      final mission:MissionPlayer = Present.of(materia.process.session.MissionSessionProvider.player(simulation));
      mission.finished = true; // Drive the skills explicitly so the test can insert a second owner.
      execute(simulation, mission, mission.jointMove(first));
      final arm = mission.toolArm(tool);
      final indices = [for (target in arm.toJointTargets([for (_ in 0...arm.group.count()) 0.0])) target.joint];
      final measured = mission.robot.robot.snapshot().positions;
      if (Math.abs(measured.get(indices[0]) - 0.2) > 0.005) throw "First joint owner missed its target";
      final planning = materia.process.WeldingPlanRunner.planning(arm, MissionPlayer.ARM_ACCELERATION);
      final independent = materia.motion.robot.ManipulatorMotion(mission.robot.robot,
        planning.compiler,
        (_) -> null,
        () -> mission.robot.runtime.pollEvents(),
        indices);
      final target = [for (index in indices) measured.get(index)];
      target[0] = 0.4;
      execute(simulation,
        mission,
        materia.motion.robot.MotionProgramSkill(independent,
        materia.motion.program.MotionProgram([materia.motion
        .program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(target),
        materia.motion.MotionOptions(),
        materia.motion.program.Blend.ExactStop)])));
      if (Math.abs(mission.robot.robot.snapshot().positions.get(indices[0]) - 0.4)
        > 0.005) {
        throw "Independent joint owner missed its target";
      }
      execute(simulation,
        mission,
        mission.jointMove({kind: "moveJoints", at: tool.contact, joints: [{joint: "robot/arm/j1", position: 0.0}]}));
      if (Math.abs(mission.robot.robot.snapshot().positions.get(indices[0]))
        > 0.005) {
        throw "Reacquired joint owner missed its target";
      }
      println('mobile joint handoff ($backend): cached owner 0.2 rad, independent owner 0.4 rad, reacquired owner 0 rad');
    }
  }

  /** Execute the generated station mission, including driving and every checked stow transition. */
  public static function runMission(_root:String, ?onlyBackend:Int, deratedPack:Bool = false):Void {
    final generated = RobotWelderSceneFixture.loadMobileMission();
    if (deratedPack) {
      // Keep the CAD enclosure and ratings intact while injecting a reduced usable-capacity test pack.
      final mobile:materia.project.SceneArtifact.SceneArtifactMobileBase = Present.of(generated.mobileBase);
      final energy:materia.project.SceneArtifact.SceneArtifactMobileEnergy = Present.of(mobile.energy);
      energy.capacityWh = 1800.0;
      energy.initialChargeFraction = 0.25;
    }
    final authored:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    final expected = Map<String, Bool>();
    var stations = 0;
    for (step in authored.steps) {
      if (step.kind == "goTo") stations++;
      if (step.kind == "weld") {
        final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(step));
        for (segment in weld.path) {
          if (expected.exists(segment.seam)) throw 'Mobile mission repeats ${segment.seam}';
          expected.set(segment.seam, true);
        }
      }
    }
    var seamCount = 0;
    for (_ in expected.keys()) seamCount++;
    if (stations == 0 || seamCount != 10) throw 'Mobile mission has $stations stations and $seamCount seams';
    final backends:Array<Int> = onlyBackend == null ? [
      ApplicationSimulation.DETERMINISTIC,
      ApplicationSimulation.MUJOCO
    ] : [onlyBackend];
    for (backend in backends) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw Present.of(simulation.error);
      }
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final beads = materia.process.session.MissionSessionProvider.beads(simulation);
      final welder = materia.process.session.SimulatedToolsSessionProvider.welder(simulation);
      if (mission == null || beads == null || welder == null) throw "Mobile welding mission is incomplete";
      final trips = mission.energy;
      if (trips == null) throw "Mobile welding mission has no battery model";
      final powerMember = materia.process.session.MissionSessionProvider.power(simulation);
      if (powerMember == null) throw "Mobile welding mission has no CAD pack integration";
      final power = cast(powerMember, SimulatedMobilePower);
      final initialBattery = power.batteryState();
      if (initialBattery == null) throw "Mobile pack did not report its initial state";
      final initialEnergy = initialBattery.remainingEnergyWattHours;
      if (initialEnergy == null) throw "Mobile pack did not report stored energy";
      var busEnergy = 0.0;
      var resistiveEnergy = 0.0;
      var weldEnergy = 0.0;
      var armEnergy = 0.0;
      var driveEnergy = 0.0;
      // Preserve the original mission allowance and the validated per-registration test allowance.
      // Authored stations each execute contact registration. Charging excursions get
      // their own bounded travel/charge allowance below and retain the clamped work frame.
      final registrations = [for (step in authored.steps) if (step.kind == "findWork") step].length;
      var limit = Present.of(simulation.activeSession()).simulationTime() + 1200 * (1 + registrations);
      var tick = 0;
      var stowing = -1;
      var reportedStep = -1;
      var reportedDockTrips = 0;
      var stepStartedAt = Present.of(simulation.activeSession()).simulationTime();
      var stepDockTrips = 0;
      var reportedProbe = "";
      var registrationDebug = "";
      var lastFinding:Null<materia.process.skill.FindContactWork> = null;
      var reportedEnergyPhase = "";
      var reportedChargeMinute = -1;
      var reportedEnergyProgressAt = stepStartedAt;
      var worst = 0.0;
      final arm = mission.toolArm(session.robotTools[0]);
      final armJoints = arm.jointIndices();
      var registrationStart:Null<Array<Float>> = null;
      var stowClearance:Null<materia.robot.collision.CollisionClearance> = null;
      var stowJoints:ReadonlyArray<Int> = [];
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < limit) {
        simulation.step();
        tick++;
        final battery = power.batteryState();
        if (battery == null || !Math.isFinite(battery.voltageVolts)
          || !Math.isFinite(battery.currentAmps) || !Math.isFinite(power.packLoadWatts)
          || power.packLoadWatts < 0) {
          throw "Executed mobile power integration has invalid measurements";
        }
        final hours = simulation.timestep / 3600.0;
        busEnergy += power.packLoadWatts * hours;
        resistiveEnergy += battery.currentAmps * battery.currentAmps * power.profile.internalResistanceOhms * hours;
        weldEnergy += power.weldAcWatts * hours;
        armEnergy += power.armMechanicalWatts * hours;
        driveEnergy += power.driveMechanicalWatts * hours;
        if (trips.dockTrips > reportedDockTrips) {
          final newTrips = trips.dockTrips - reportedDockTrips;
          reportedDockTrips = trips.dockTrips;
          limit += 1200 * newTrips;
          println('mobile welding ($backend): energy dock trip $reportedDockTrips; mission allowance extended to $limit s');
        }
        final energyPhase = mission.energyTransferPhase();
        final chargeMinute = (trips.chargeSeconds / 60).toInt();
        if (energyPhase == "to-dock" && reportedEnergyPhase != "to-dock") {
          final positions = mission.robot.robot.snapshot().positions;
          for (joint in armJoints) {
            if (Math.abs(positions.get(joint))
              > 0.01) {
              throw 'Energy dock trip ${trips.dockTrips} left the torch outside its ready posture';
            }
          }
          println('mobile welding ($backend): torch stowed at the checked ready posture before dock travel');
        }
        if (energyPhase != "idle" && (energyPhase != reportedEnergyPhase
          || (energyPhase == "charging" && chargeMinute != reportedChargeMinute))) {
          reportedEnergyPhase = energyPhase;
          reportedChargeMinute = chargeMinute;
          println('mobile welding ($backend): energy phase $energyPhase at ${Present.of(simulation.activeSession()).simulationTime()} s; '
            + '${trips.chargedWattHours} Wh charged in ${trips.chargeSeconds} s');
        }
        final energyProgressAt = Present.of(simulation.activeSession()).simulationTime();
        if (energyPhase != "idle" && energyProgressAt - reportedEnergyProgressAt >= 60) {
          reportedEnergyProgressAt = energyProgressAt;
          final state = mission.localization.state();
          final pose = state == null ? "unknown"
            : '(${state.pose.x.roundTo(3)},${state.pose.y.roundTo(3)},${state.pose.yaw.roundTo(3)})';
          println('mobile welding ($backend): energy progress $energyPhase at ${energyProgressAt} s; '
            + 'nav=${mission.navigating()} replans=${mission.replans()} map=$pose, '
            + '${trips.chargedWattHours} Wh charged in ${trips.chargeSeconds} s');
        }
        if (mission.stepIndex != reportedStep) {
          final previousStep = reportedStep;
          reportedStep = mission.stepIndex;
          stepStartedAt = Present.of(simulation.activeSession()).simulationTime();
          stepDockTrips = trips.dockTrips;
          final kind = reportedStep < authored.steps.length ? authored.steps[reportedStep].kind : "done";
          println('mobile welding ($backend): step $reportedStep $kind at ${Present.of(simulation.activeSession()).simulationTime()} s');
          if (kind == "findWork") {
            registrationStart = [for (joint in armJoints) mission.robot.robot.snapshot().positions.get(joint)];
            if (previousStep >= 0 && authored.steps[previousStep].kind == "goTo") {
              final job:materia.project.SceneContactRegistration.SceneContactWork =
                Present.of(authored.steps[reportedStep].contactWork);
              final target = MissionPlayer.floorPose(authored.steps[previousStep]);
              final localized = mission.localization.state();
              if (localized == null) throw 'Station ${reportedStep} has no measured pose after goTo';
              final positionError = Math.sqrt(Math.pow(localized.pose.x - target.x,
                2) + Math.pow(localized.pose.y - target.y,
                2));
              final headingError = Math.abs(Math.atan2(Math.sin(localized.pose.yaw - target.yaw),
                Math.cos(localized.pose.yaw - target.yaw)));
              final positionLimit = Math.min(job.translation[0], job.translation[1]) * 0.5 + 1e-6;
              final headingLimit = job.rotation[2] * 0.5 + 1e-6;
              if (positionError > positionLimit || headingError
                > headingLimit) {
                throw 'Station ${reportedStep} parked ${positionError} m / ${headingError} rad from its contact-work envelope '
                  + '(${positionLimit} m / ${headingLimit} rad)';
              }
              println('mobile welding ($backend): station ${reportedStep} parked within ${positionError} m / ${headingError} rad');
            }
          } else if (kind == "weld" && previousStep >= 0 && authored.steps[previousStep].kind == "findWork") {
            final start:Array<Float> = Present.of(registrationStart);
            final positions = mission.robot.robot.snapshot().positions;
            for (index in 0...armJoints.length) {
              if (Math.abs(positions.get(armJoints[index]) - start[index])
                > 0.005) {
                throw 'Contact registration changed the planned starting posture at joint ${armJoints[index]}';
              }
            }
            registrationStart = null;
            println('mobile welding ($backend): contact registration restored its starting posture');
          }
        }
        if (mission.stepIndex < authored.steps.length && authored.steps[mission.stepIndex].kind == "findWork") {
          final activeSkill = mission.runner.activeSkill();
          final finding:Null<materia.process.skill.FindContactWork> =
            (activeSkill is materia.process.skill.FindContactWork)
            ? cast(activeSkill, materia.process.skill.FindContactWork) : null;
          if (finding != null) lastFinding = finding;
          if (finding != null && finding.runner != null) {
            final active = finding.runner;
            final progress =
              '${mission.stepIndex}: ${active.sequence.normals.length + 1}/${active.sequence.index + 1} ${active.probe.phase}';
            if (progress != reportedProbe) {
              reportedProbe = progress;
              println('mobile welding ($backend): probe $progress at ${Present.of(simulation.activeSession()).simulationTime()} s');
            }
          }
        }
        if (mission.failure != null) {
          final state = mission.localization.state();
          final overlay = mission.overlay();
          final failedStep = mission.stepIndex < authored.steps.length ? authored.steps[mission.stepIndex] : null;
          final goalText = if (failedStep == null) "none" else if (failedStep.kind == "findWork")
            "findWork contact registration" else materia.project.CanonicalJson.write(failedStep);
          if (failedStep != null
            && failedStep.kind == "findWork" && lastFinding != null && lastFinding.runner != null) {
            final sequence = lastFinding.runner.sequence;
            final delta = sequence.envelope.nominalWork.inverse().compose(sequence.envelope.estimate());
            final shift = delta.translation();
            final rotation = delta.rotation();
            final joints = [for (joint in armJoints) mission.robot.robot.snapshot().positions.get(joint)];
            final tcp = arm.tcpPose(joints).translation();
            registrationDebug =
              ' registration=${sequence.contacts.length} contacts/${sequence.normals.length} planes, '
              + 'envelope=${sequence.envelope.cells} cells, nominal shift=(${shift.x},${shift.y},${shift.z}), '
              + 'rotation=(${rotation.x},${rotation.y},${rotation.z},${rotation.w}), tcp=(${tcp.x},${tcp.y},${tcp.z})';
            final stage = sequence.activeStage();
            if (stage != null) {
              final last = stage.probes[stage.probes.length - 1].approachJoints;
              if (last != null) {
                final error = [for (index in 0
                  ...armJoints.length) mission.robot.robot.snapshot().positions.get(armJoints[index]) - last[index]];
                registrationDebug += ' last-probe joint error=(${error.join(",")})';
              }
            }
          }
          final pose = state == null ? "unknown" : '(${state.pose.x}, ${state.pose.y}, ${state.pose.yaw})';
          final odometryPose = overlay?.odometry;
          final odometry = odometryPose
            == null ? "unknown" : '(${odometryPose.x}, ${odometryPose.y}, ${odometryPose.yaw})';
          final route = overlay
            == null ? "[]" : '[${[for (point in overlay.route) '(${point.x},${point.y})'].join(", ")}]';
          throw 'Mobile weld ($backend) failed at ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}; '
            + 'pose=$pose odom=$odometry goal=$goalText$registrationDebug nav=${mission.navigating()} '
            + 'replans=${mission.replans()} route=$route';
        }
        if (deratedPack) {
          final elapsedInStep = Present.of(simulation.activeSession()).simulationTime() - stepStartedAt;
          final stepAllowance = 1200 * (1 + trips.dockTrips - stepDockTrips);
          if (elapsedInStep > stepAllowance) {
            final reading = welder.reading();
            throw 'Mobile mission step ${mission.stepIndex} made no progress for $elapsedInStep/$stepAllowance s: '
              + 'energy=${mission.energyTransferPhase()}, nav=${mission.navigating()}, weldStep=${mission.weldingStep()}, '
              + 'arc=${reading.arc}, weldPower=${reading.powerW} W, trips=${trips.dockTrips}, '
              + 'charged=${trips.chargedWattHours} Wh, charging=${trips.chargeSeconds} s';
          }
        }
        final weldStep = mission.weldingStep();
        if (weldStep >= 0 && welder.reading().arc) {
          final tip = beads.toFrame(weldStep, welder.tip());
          var nearest = Math.POSITIVE_INFINITY;
          for (bead in beads.beadOf(weldStep).beads) {
            final relative = [for (axis in 0...3) tip[axis] - bead.start[axis]];
            var along = 0.0;
            for (axis in 0...3) along += relative[axis] * bead.tangent[axis];
            final point = bead.pointAt(Math.min(bead.length, Math.max(0.0, along)));
            var squared = 0.0;
            for (axis in 0...3) squared += Math.pow(tip[axis] - point[axis], 2);
            nearest = Math.min(nearest, Math.sqrt(squared));
          }
          worst = Math.max(worst, nearest);
          if (tick % 5 == 0) {
            final hit = mission.clearanceViolation(nearest <= materia.process.WeldPathPlanner.CONTACT_ZONE);
            if (hit != null) throw 'Mobile weld clearance: ${hit.a}/${hit.b}';
          }
        }
        final index = mission.completed;
        if (index < authored.steps.length && authored.steps[index].kind == "stow") {
          if (stowing != index) {
            stowing = index;
            final tool = session.robotTools[0];
            stowJoints = mission.toolArm(tool).jointIndices();
            stowClearance = mission.collisionScene(mission.toolArm(tool),
              [for (step in authored.steps) if (step.kind == "weld") cast(Present.of(WeldingArtifact.weld(step)),
              SceneArtifactWeld).metal])
              .clearance(() -> materia.collision.native.NativeCollisionWorld());
          }
          if (tick % 5 == 0) {
            final clear:materia.robot.collision.CollisionClearance = Present.of(stowClearance);
            final positions = mission.robot.robot.snapshot().positions;
            final q = [for (joint in stowJoints) positions.get(joint)];
            final hit = clear.violation(q);
            if (hit
              != null) {
              throw 'Mobile stow clearance: ${hit.a}/${hit.b}, ${hit.distance} m < ${hit.required} m; joints=${q.join(",")}; time=${Present.of(simulation.activeSession()).simulationTime()} s';
            }
          }
        }
        if (index < authored.steps.length && authored.steps[index].kind != "weld"
          && welder.reading().arc) {
          throw "Mobile mission moves between welds with the arc established";
        }
      }
      if (!mission.finished || worst > 0.0015) {
        final now = Present.of(simulation.activeSession()).simulationTime();
        throw 'Mobile weld incomplete or off seam ($worst m): finished=${mission.finished}, '
          + 'step=${mission.stepIndex}/${authored.steps.length}, completed=${mission.completed}, time=$now/$limit s, '
          + 'phase=${mission.energyTransferPhase()}, nav=${mission.navigating()}, weldStep=${mission.weldingStep()}, '
          + 'dockTrips=${trips.dockTrips}, charged=${trips.chargedWattHours} Wh, '
          + 'charging=${trips.chargeSeconds} s';
      }
      if (deratedPack) {
        if (trips.dockTrips == 0 || trips.chargedWattHours <= 0 || trips.chargeSeconds
          <= 0) {
          throw 'Derated mobile pack did not dock, charge and resume: ${trips.dockTrips} trips, '
            + '${trips.chargedWattHours} Wh, ${trips.chargeSeconds} s';
        }
      } else if (trips.dockTrips != 0 || trips.chargedWattHours != 0) {
        throw 'Full mobile pack made an unnecessary charging trip: ${trips.dockTrips} trips, '
          + '${trips.chargedWattHours} Wh';
      }
      final finalBattery = power.batteryState();
      if (finalBattery == null) throw "Mobile pack did not report its final state";
      final finalEnergy = finalBattery.remainingEnergyWattHours;
      if (finalEnergy == null || !(weldEnergy > 0) || !(busEnergy > weldEnergy)
        || finalEnergy <= 0) {
        throw "Complete mobile weld did not integrate its powered work into stored pack energy";
      }
      if (!deratedPack && Math.abs((initialEnergy - finalEnergy) - busEnergy - resistiveEnergy)
        > 0.002) {
        throw 'Full pack energy balance differs from executed bus and resistance losses: '
          + '${initialEnergy - finalEnergy} Wh stored loss, $busEnergy Wh bus, $resistiveEnergy Wh resistance';
      }
      println('mobile power ($backend): $busEnergy Wh bus, $resistiveEnergy Wh resistance, '
        + '$weldEnergy Wh welding AC, $armEnergy Wh arm and $driveEnergy Wh drive mechanical; $finalEnergy Wh remaining');
      final lengths:Array<String> = [];
      final legs:Array<String> = [];
      for (entry in beads.beads) {
        final bead = entry.bead;
        final leg = bead.meanLeg(0.3, 0.7);
        if (Math.abs(leg - entry.weld.legSize) > 0.0005
          || Math.abs(bead.extent() - bead.length) > 0.002 || bead.gaps()
          > 0) {
          throw 'Mobile bead ${entry.step}/${entry.segment}: leg ${leg * 1000} mm, extent ${bead.extent() * 1000} mm';
        }
        legs.push('${Math.fround(leg * 10000) / 10}');
        lengths.push('${Math.fround(bead.extent() * 10000) / 10}');
      }
      println('mobile welding ($backend): $stations stations, $seamCount seams, ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s; legs ${legs.join("/")} mm, lengths ${lengths.join("/")} mm, clear stow; energy ${trips.dockTrips} dock trips, ${trips.chargedWattHours.roundTo(1)} Wh in ${trips.chargeSeconds.roundTo(1)} s');
    }
  }

  static function position(simulation:ApplicationSimulation, id:String):Array<Float> {
    for (entry in simulation.capturePresentationSnapshot().environment) {
      if (entry.id
        == id) {
        return entry.position.copy();
      }
    }
    throw 'Missing mobile welding part $id';
  }
  public static function run(_root:String):Void {
    final generated = RobotWelderSceneFixture.loadMobile();
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw Present.of(simulation.error);
      }
      final base = simulation.mobileBase();
      if (base == null) throw "Mobile welding carrier has no CAD-derived drive";
      for (_ in 0...20) simulation.step();
      final plate = position(simulation, "project:robot/basePlate");
      final source = position(simulation, "project:robot/source");
      final pack = position(simulation, "project:robot/battery");
      final t0 = Present.of(simulation.activeSession()).simulationTime();
      base.command(Twist2(0.2, 0));
      final until = t0 + 2 - 1e-9;
      while (Present.of(simulation.activeSession()).simulationTime() < until) simulation.step();
      final travel = Present.of(simulation.activeSession()).simulationTime() - t0;
      final moved = position(simulation, "project:robot/basePlate");
      final dx = moved[0] - plate[0];
      if (Math.abs(dx - 0.2 * travel) > 0.02) throw 'Mobile welder drive moved $dx m in $travel s';
      for (item in [{id: "project:robot/source", start: source}, {id: "project:robot/battery", start: pack}]) {
        final observed = position(simulation, item.id);
        if (Math.abs(observed[0] - item.start[0] - dx) > 1e-3 || Math.abs(observed[2] - item.start[2])
          > 1e-3) {
          throw 'Carried welding equipment ${item.id} does not follow the chassis';
        }
      }
      base.stop();
      println('mobile welder ($backend): ${Math.round(dx * 1000)} mm in $travel s; battery and source follow chassis');
    }
  }

  /** External work frames and bead hosts follow their real scene bodies, independent of robot membership. */
  public static function runFrames(_root:String):Void {
    final generated = RobotWelderSceneFixture.loadMobile();
    final seam = RobotWelderSceneFixture.loadSeam();
    generated.missions = seam.missions;
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw Present.of(simulation.error);
      }
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final beads = materia.process.session.MissionSessionProvider.beads(simulation);
      if (mission == null || beads == null) throw "External mobile weld has no mission or bead host";
      final step:SceneArtifactWeld = Present.of(WeldingArtifact.weld(cast(Present.of(generated.missions)[0],
        materia.project.SceneArtifact.SceneArtifactMission).steps[0]));
      final frame = mission.assemblyParts.get("project:" + step.frame);
      final host = mission.assemblyParts.get("project:" + step.metal);
      if (frame.pieces.length == 0
        || host.id != "project:work/weldMetal") {
        throw "External weld lost CAD physical geometry";
      }
      final before = frame.pose();
      final designed = materia.cad.modeling.AssemblyState(Present.of(generated.assemblyDefinition),
        generated.assemblyState).worldPose(Present.of(step.frame));
      for (axis in 0...3) {
        if (Math.abs(before.position[axis] - [designed.x,
          designed.y, designed.z][axis] * 0.001) > 1e-6) {
          throw "External CAD frame is displaced by its preview centre";
        }
      }
      final object = [for (entry in simulation.simulatedObjects) if (entry.id == frame.id) entry.object][0];
      final physics:materia.robot.simulation.Simulation = Present.of(simulation.simulation);
      final body = physics.objectPose(object);
      object.teleport(materia.spatial.Transform3(body.x + 0.012,
        body.y - 0.008,
        body.z,
        body.qx,
        body.qy,
        body.qz,
        body.qw));
      final after = frame.pose();
      final reference = torch(mission).referenceFrame(step);
      final deposited = beads.referenceOf(0).positionArray();
      for (axis in 0...3) {
        final expected = before.position[axis] + [0.012, -0.008, 0.0][axis];
        if (Math.abs(after.position[axis] - expected) > 1e-6 || Math.abs(deposited[axis] - expected)
          > 1e-6) {
          throw "External bead frame does not follow the live body";
        }
      }
      if (Math.abs(reference.translation().x - after.position[0])
        > 1e-6) {
        throw "Weld motion and deposition use different frames";
      }
      final tool = session.robotTools[0];
      final arm = mission.toolArm(tool);
      final positions = mission.robot.robot.snapshot().positions;
      final q = [for (target in arm.toJointTargets([for (_ in 0...arm.dofCount()) 0.0])) positions.get(target.joint)];
      final clear = mission.collisionScene(arm, [step.metal])
        .clearance(() -> materia.collision.native.NativeCollisionWorld());
      final prior = clear.violation(q);
      if (prior != null) throw 'Mobile carrier ready pose is not clear: ${prior.a}/${prior.b}';
      final nozzlePart = mission.assemblyParts.get("project:robot/arm/tool/nozzle");
      final nozzlePose = nozzlePart.pose();
      final rotatedCenter = AssemblyRobot.rotate(nozzlePose.rotation, nozzlePart.center);
      final nozzle = [for (axis in 0...3) nozzlePose.position[axis] + rotatedCenter[axis]];
      object.teleport(materia.spatial.Transform3(nozzle[0], nozzle[1], nozzle[2], body.qx, body.qy, body.qz, body.qw));
      final blocked = mission.collisionScene(arm, [step.metal])
        .clearance(() -> materia.collision.native.NativeCollisionWorld()).violation(q);
      final workpiece = step.frame;
      if (blocked == null || (blocked.a != workpiece && blocked.b != workpiece))
        throw "External workpiece collision is missing from the weld planner";
      println('mobile weld frames ($backend): CAD centre restored, 12/-8 mm live displacement follows motion and bead');
    }
  }
}
