package app;

import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.session.MissionFastening;
import materia.process.screwdriving.session.ScrewdrivingTools;
import materia.process.session.AssemblyRobot;
import materia.project.SceneArtifact;
import materia.robot.execution.ProcessEventValue;
import materia.robot.simulation.Simulation;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Int64;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class ScrewdrivingProjectTests {
  /** Supply/entry adapters must preserve each named authored joint program. */
  static function checkReferenceTighteningResults(results:Array<materia.process.screwdriving.ScrewdrivingRunner.TighteningResult>,
      steps:Array<materia.project.SceneArtifact.SceneArtifactMissionStep>,
      context:String):Void {
    for (result in results) {
      final matches:Array<materia.process.screwdriving.SceneScrewDefinition.SceneScrew> = [];
      for (step in steps) {
        final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step), steps);
        if (job != null && job.fastening == result.fastening) matches.push(job);
      }
      check(matches.length == 1, context + ": result must identify one authored fastening: " + result.fastening);
      final program = matches[0].program;
      check(program.targetTorqueSource == "simulation-reference:robot-screwdriver/M6"
        && result.outcome == materia.robot.tool.ScrewdriverContract.OK
        && Math.abs(result.torqueNm - program.targetTorque) < 1e-8,
        context
        + ': ${result.fastening}, outcome ${result.outcome}, torque ${result.torqueNm}, authored ${program.targetTorque}');
    }
  }

  public static function checkScrewdrivingEquipment(_root:String):Void {
    final generated = ScrewdrivingSceneFixture.loadEquipment();
    final tools = generated.robotTools;
    if (tools == null
      || tools.length != 1 || tools[0].kind != "screwdriver") {
      throw "Equipment project must carry one screwdriver";
    }
    final tool = tools[0];
    final driver = ScrewdrivingArtifact.screwdriver(tool);
    if (driver == null) throw "Equipment project lost its screwdriver description";
    check(generated.missions == null, "The equipment preview has no tightening mission yet");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.openGeneratedProject(generated, null);
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer simulation.clear();
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'Screwdriver equipment builds on backend $backend: ${simulation.error}');
      check(materia.process.session.MissionSessionProvider.player(simulation) == null,
        "The equipment has no driving mission before SD6");
      simulation.step();
      var driverFrame = false;
      for (robot in simulation.snapshot().robots()) {
        for (frame in robot.sensors.toArray()) {
          if (frame.kind
            == materia.robot.tool.ScrewdriverContract.SENSOR_KIND) {
            driverFrame =
              materia.robot.tool.ScrewdriverContract.valid(frame.values.toArray());
          }
        }
      }
      check(driverFrame, "The equipment publishes an idle screwdriver frame on both backends");
    }
    println("Screwdriver equipment project passed on MuJoCo and the test backend");
  }

  /** Actual vacuum loss while the arm is moving must stop before a replacement can start. */
  public static function checkScrewdrivingLoss(_root:String):Void {
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      for (pickup in [true, false]) {
        println('Screwdriving CAD: begin transport loss backend $backend, pickup $pickup');
        final generated = ScrewdrivingSceneFixture.loadAssembly();
        final definition = Present.of(generated.missions)[0];
        if (definition == null || definition.steps.length != 4) throw "Transport-loss cell lost its CAD mission";
        final job = materia.process.screwdriving.SceneScrewInvocation
          .job(ScrewdrivingArtifact.invocation(definition.steps[0]), definition.steps);
        if (job == null) throw "Transport-loss cell lost its first fastening";
        definition.steps = [definition.steps[0]];
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        defer {
          simulation.clear();
          session.dispose();
        }
        session.openGeneratedProject(generated, null);
        check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
          'Transport-loss cell builds: ${simulation.error}');
        final mission = materia.process.session.MissionSessionProvider.player(simulation);
        final clock = simulation.activeSession();
        final original = simulation.environmentObject("project:" + job.screw);
        if (mission == null || clock == null || original == null) throw "Transport-loss cell lost its original body";
        var injected = false;
        var observedStop = false;
        var previousArm:Array<Float> = [];
        var previousPhase = "";
        while (!mission.finished && mission.failure == null && clock.simulationTime() < 300) {
          simulation.step();
          final active = MissionFastening.require(mission).screwing;
          if (active != null) {
            final phase = '${@:privateAccess active.phase}';
            if (injected && phase == "ProcessStop") observedStop = true;
            final arm = MissionFastening.require(mission).screwArm;
            if (arm == null) throw "Transport-loss cell lost its arm";
            final robot = @:privateAccess mission.robot;
            final snapshot = robot.runtime.snapshot();
            final positions = [for (index in arm.jointIndices()) snapshot.q.get(index)];
            var moving = false;
            if (phase == previousPhase && previousArm.length == positions.length) {
              for (index in 0
                ...positions.length) {
                if (Math.abs(positions[index] - previousArm[index]) > 0.000001) moving = true;
              }
            }
            if (!injected && phase == (pickup ? "PickupRetract" : "WorkApproach")) {
              if (moving) {
                final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
                if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
                  throw "Transport-loss cell lost its observer";
                final driver = ScrewdrivingTools.of(tools).drivers[0];
                if (driver.carried() != original) throw "Vacuum-loss injection has no original body held";
                driver.runtime.writeOutput(driver.channels.vacuum, ProcessEventValue.Digital(false));
                injected = true;
              }
            }
            previousArm = positions;
            previousPhase = phase;
          }
        }
        check(injected && observedStop,
          'Actual arm motion loses vacuum and enters the controlled-stop phase (injected $injected, stopped $observedStop, failure ${mission.failure})');
        check(mission.finished && mission.failure == null && mission.completed == 1,
          'Transport loss recovers and installs its reserve: ${mission.failure}, time ${clock.simulationTime()}');
        check(MissionFastening.require(mission).runs.length == 1, "Transport loss retains one named fastening report");
        final report = MissionFastening.require(mission).runs[0];
        check(report.finished && !report.failed
          && report.fault == null && report.attempts.length == 2 && report.attempts[0].screw == job.screw
          && report.attempts[0].result.outcome == materia.robot.tool.ScrewdriverContract.SCREW_LOST
          && report.attempts[0].disposition == materia.process.screwdriving.FasteningRunReport.ScrewDisposition.Lost,
          "The original body is reported lost, with no fabricated rejection or arm fault");
        final installed = report.installed();
        if (installed == null) throw "Transport-loss replacement has no installed identity";
        final body = simulation.environmentObject("project:" + installed);
        check(installed != job.screw && body != null
          && mission.assemblyParts.get("project:" + job.frame).carries(body)
          && materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
          "The exact replacement is installed after the controlled stop");
        final robot = @:privateAccess mission.robot;
        check(robot.runtime.snapshot().faultCode == 0,
          "Transport loss does not dismiss or fabricate a runtime safety fault");
        println('Screwdriving CAD: end transport loss backend $backend, pickup $pickup');
      }
    }
    println("Screwdriving transport loss passed during pickup and transfer on both backends");
  }

  /** Four actual CAD screws, separate replacements and physical reject-bin recovery. */
  public static function checkScrewdrivingAssembly(_root:String, ?selectedBackend:Int, ?selectedDamaged:Bool):Void {
    for (backend in [ApplicationSimulation.MUJOCO,
      ApplicationSimulation.DETERMINISTIC]) {
      for (damaged in [false, true]) {
        if ((selectedBackend != null
          && backend != selectedBackend) || (selectedDamaged != null && damaged != selectedDamaged)) {
          continue;
        }
        println('Screwdriving CAD: begin whole backend $backend, damaged $damaged');
        final generated = ScrewdrivingSceneFixture.loadAssembly();
        final definition = Present.of(generated.missions)[0];
        if (definition == null || definition.steps.length != 4) throw "Whole screw cell lost its mission";
        final jobs:Array<materia.process.screwdriving.SceneScrewDefinition.SceneScrew> = [];
        for (step in definition.steps) {
          final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
            definition.steps);
          if (job == null) throw "Whole cell lost a fastening";
          jobs.push(job);
        }
        check([for (job in jobs) job.screw].join(",")
          == "work/flange/screw1,work/flange/screw3,work/flange/screw2,work/flange/screw4",
          "Whole flange uses CAD cross order");
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        defer {
          simulation.clear();
          session.dispose();
        }
        session.openGeneratedProject(generated, null);
        check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
          'Whole screw cell builds: ${simulation.error}');
        final mission = materia.process.session.MissionSessionProvider.player(simulation);
        final clock = simulation.activeSession();
        final original = simulation.environmentObject("project:" + jobs[0].screw);
        if (mission == null || clock == null || original == null) throw "Whole cell lost its identified first screw";
        var injected = false;
        var observedStep = -1;
        while (!mission.finished && mission.failure == null && clock.simulationTime() < 600) {
          if (mission.stepIndex != observedStep) {
            observedStep = mission.stepIndex;
            println('Whole screw transition $observedStep at ${clock.simulationTime()}');
            _ = std.io.Stdio.stdout().flush();
          }
          simulation.step();
          if (damaged && !injected) {
            final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
              throw "Whole cell lost its mounted observer";
            final driver = ScrewdrivingTools.of(tools).drivers[0];
            final setup = @:privateAccess driver.setups.get(jobs[0].slot);
            if (setup != null && setup.screw == original) {
              final priorWork = setup.work;
              setup.work = () -> priorWork() with {damagedLeadIn: true};
              injected = true;
            }
          }
        }
        final currentScrew = MissionFastening.require(mission).screwing;
        final currentPhase = currentScrew == null ? "none" : '${@:privateAccess currentScrew.phase}';
        check(mission.finished && mission.failure == null && mission.completed == 4,
          'Whole screw sequence completes: ${mission.failure}, time ${clock.simulationTime()}, step ${mission.stepIndex}, phase ${currentPhase}, q ${(@:privateAccess mission.robot).runtime.snapshot().q.toArray()}');
        check(!damaged || injected, "Cross-thread injection targets the original body rather than its replacement");
        check(MissionFastening.require(mission).runs.length == 4, "Every fastening has a run report");
        for (index in 0...jobs.length) {
          final job = jobs[index];
          final report = MissionFastening.require(mission).runs[index];
          check(report.fastening == job.fastening && report.finished && !report.failed && report.fault == null,
            "Each named fastening finishes with a measured OK");
          check(report.attempts.length == (damaged && index == 0 ? 2 : 1),
            "Only the damaged screw consumes its one replacement");
          final last = report.attempts[report.attempts.length - 1];
          check(last.result.outcome == materia.robot.tool.ScrewdriverContract.OK
            && Math.abs(last.result.torqueNm - job.program.targetTorque) < 1e-8,
            "Final torque comes from the actual qualified cycle");
          final installed = report.installed();
          if (installed == null) throw "Completed fastening has no installed body";
          final body = simulation.environmentObject("project:" + installed);
          if (body == null) throw "Completed fastening lost its actual installed occurrence";
          final fixture = mission.assemblyParts.get("project:" + job.frame);
          check(fixture.carries(body), "The exact threaded fixture carries the actual installed body");
          final actual = mission.assemblyParts.get("project:" + installed).pose();
          final live = fixture.pose();
          final socket = AssemblyFrames.compose(AssemblyFrame(actual.position[0], actual.position[1],
            actual.position[2], actual.rotation[0], actual.rotation[1], actual.rotation[2], actual.rotation[3]),
            job.socket);
          final seat = AssemblyFrames.compose(AssemblyFrame(live.position[0], live.position[1], live.position[2],
            live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]),
            job.seat);
          final offset = AssemblyFrames.compose(AssemblyFrames.inverse(seat), socket);
          check(Math.sqrt(offset.x * offset.x + offset.y * offset.y) <= job.simulation.leadInMm / 1000
            && Math.abs(offset.z) < 0.00015,
            'Installed screw "$installed" remains on its actual CAD seat: ${materia.project.CanonicalJson.write(offset)}');
        }
        if (damaged) {
          final first = MissionFastening.require(mission).runs[0];
          check(first.attempts[0].result.outcome == materia.robot.tool.ScrewdriverContract.CROSS_THREAD
            && first.attempts[0].result.angle > 0,
            "Recovery retains the measured cross-thread result and driven angle");
          check(first.installed() != jobs[0].screw, "Recovery installs a distinct identified replacement");
          for (_ in 0...100) simulation.step();
          final bin = mission.assemblyParts.get("project:reject/floor").pose();
          final dropped = mission.simulation.objectPose(original);
          check(Math.abs(dropped.x - bin.position[0]) < 0.036 && Math.abs(dropped.y - bin.position[1]) < 0.036
            && dropped.z > bin.position[2] && dropped.z < bin.position[2] + 0.06,
            'The actual failed screw rests inside the physical reject bin: ${materia.project.CanonicalJson.write(dropped)}');
        }
        check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
          "Whole assembly leaves no body on the bit");
        println('Screwdriving CAD: end whole backend $backend, damaged $damaged');
      }
    }
    println("Screwdriving CAD: begin whole portable export");
    final portable = SceneArtifact.decode(ScrewdrivingSceneFixture.exportAssembly());
    final flags = portable.project;
    final mission = Present.of(portable.missions)[0];
    check(flags != null && flags.dynamicParts.length == 8 && mission != null && mission.steps.length == 4,
      "Portable assembly retains all eight identified screw supplies and four CAD fastenings");
    if (mission == null) throw "Portable assembly lost its mission";
    for (step in mission.steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        mission.steps);
      check(job != null && job.recovery != null, "Portable assembly preserves each exact replacement and reject frame");
    }
    println("Screwdriving CAD: end whole portable export");
    if (selectedBackend == null && selectedDamaged == null)
      println("Screwdriving whole assembly passed on both backends with cross-thread replacement recovery");
    else println('Screwdriving whole assembly focused check passed: backend $selectedBackend, damaged $selectedDamaged');
  }

  /**
   * The whole flange with physical thread engagement: each screw is driven through a stiff thread coupling on MuJoCo
   * instead of the process model's kinematic pose, and must reach the same qualified outcome on its CAD seat.
   */
  public static function checkScrewPhysicalThread(_root:String):Void {
    final generated = ScrewdrivingSceneFixture.loadAssembly();
    final definition = Present.of(generated.missions)[0];
    if (definition == null || definition.steps.length != 4) throw "Whole screw cell lost its mission";
    definition.extensions = [
      ScrewdrivingArtifact.missionExtension({
        screwEngagement: {
          mode: materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.PhysicalThread,
          maximumAxialForceN: 200,
          threadStiffnessNPerM: 1.0e7
        }
      })
    ];
    final jobs = [for (step in definition.steps)
      materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
      definition.steps)];
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.clear();
      session.dispose();
    }
    session.openGeneratedProject(generated, null);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      'Physical-thread screw cell builds: ${simulation.error}');
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    final clock = simulation.activeSession();
    if (mission == null || clock == null) throw "Physical-thread cell lost its mission or session";
    var engaged = 0;
    var wasAttached = false;
    var traceAt = 0.0;
    while (!mission.finished && mission.failure == null && clock.simulationTime() < 600) {
      simulation.step();
      final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
      final attached = tools != null
        && ScrewdrivingTools.of(tools).drivers.length == 1
        && ScrewdrivingTools.of(tools).drivers[0].physicalThreadAttached();
      if (attached && !wasAttached) engaged++;
      if (std.process.Environment.variable("PHYSICAL_THREAD_TRACE") == "1"
        && tools != null && ScrewdrivingTools.of(tools).drivers.length == 1 && clock.simulationTime() >= traceAt) {
        traceAt = clock.simulationTime() + 0.25;
        final driver = ScrewdrivingTools.of(tools).drivers[0];
        final body = driver.carried();
        final pose = body == null ? null : @:privateAccess driver.simulation.objectPose(body);
        final entry = screwEntryError(driver, pose);
        println('Physical thread trace ${clock.simulationTime().roundTo(2)} s step ${mission.stepIndex}: '
          + '${materia.project.CanonicalJson.write(driver.reading())}, carriage ${@:privateAccess driver.carriage}, '
          + 'spindle ${driver.spindlePosition()}, screw ${pose == null ? "none" : '${pose.x},${pose.y},${pose.z}'}, '
          + 'entry $entry');
      }
      wasAttached = attached;
    }
    check(mission.finished && mission.failure == null && mission.completed == 4,
      'Physical-thread sequence completes: ${mission.failure}, time ${clock.simulationTime()}, step ${mission.stepIndex}');
    check(engaged == 4, 'Every fastening is driven through the physical thread: $engaged engagements');
    for (index in 0...jobs.length) {
      final job = jobs[index];
      final report = MissionFastening.require(mission).runs[index];
      if (job == null) throw "Physical-thread cell lost a fastening";
      final last = report.attempts[report.attempts.length - 1];
      check(report.finished && !report.failed && last.result.outcome == materia.robot.tool.ScrewdriverContract.OK
        && Math.abs(last.result.torqueNm - job.program.targetTorque) < 1e-8,
        'Physical thread keeps the qualified outcome of "${job.fastening}": ${last.result.outcome}, ${last.result.torqueNm} N m');
      final installed = report.installed();
      if (installed == null) throw "Completed fastening has no installed body";
      final actual = mission.assemblyParts.get("project:" + installed).pose();
      final live = mission.assemblyParts.get("project:" + job.frame).pose();
      final socket = AssemblyFrames.compose(AssemblyFrame(actual.position[0], actual.position[1],
        actual.position[2], actual.rotation[0], actual.rotation[1], actual.rotation[2], actual.rotation[3]),
        job.socket);
      final seat = AssemblyFrames.compose(AssemblyFrame(live.position[0], live.position[1], live.position[2],
        live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]),
        job.seat);
      final offset = AssemblyFrames.compose(AssemblyFrames.inverse(seat), socket);
      check(Math.sqrt(offset.x * offset.x + offset.y * offset.y) <= job.simulation.leadInMm / 1000
        && Math.abs(offset.z) < 0.00015,
        'Physically threaded screw "$installed" seats on its CAD seat: ${materia.project.CanonicalJson.write(offset)}');
    }
    println("Screwdriving physical thread passed: four MuJoCo fastenings through a stiff thread coupling");
  }

  /** Register a known displaced CAD fixture by screwdriver touch before its named screws run. */
  public static function checkScrewdriverTouchRegistration(_root:String):Void {
    final backends = std.process.Environment.variable("PROJECT_SOURCE_DETERMINISTIC_ONLY") == "1"
      ? [ApplicationSimulation.DETERMINISTIC] : [
        ApplicationSimulation.MUJOCO,
        ApplicationSimulation.DETERMINISTIC
      ];
    for (backend in backends) {
      final generated = ScrewdrivingSceneFixture.loadRegistered();
      final missionDefinition = Present.of(generated.missions)[0];
      final definition = generated.assemblyDefinition;
      final stateRecord = generated.assemblyState;
      if (missionDefinition == null || missionDefinition.steps.length != 5 || definition == null
        || stateRecord == null) {
        throw "Touch-registration cell lost its probe step, four fastenings or assembly state";
      }
      final find = missionDefinition.steps[0];
      final job = find.contactWork;
      if (find.kind != "findWork"
        || job == null || job.frame != "work/plate") {
        throw "Touch-registration cell lost its named CAD work frame";
      }
      final tools = generated.robotTools;
      if (tools == null
        || tools.length != 1 || tools[0].kind != "screwdriver") {
        throw "Touch-registration cell lost its screwdriver";
      }
      final sensors = generated.robotSensors == null ? [] : [for (sensor in generated.robotSensors) if (sensor.kind
        == "tool_contact" && sensor.mount.occurrence == tools[0].contact.occurrence
        && sensor.mount.connector == tools[0].contact.connector) sensor];
      if (sensors.length != 1) throw "Touch-registration cell needs one digital sensor at its screwdriver TCP";

      final flat = materia.assembly.AssemblyDefinitionFlattener.flatten(definition);
      final original = AssemblyState(flat, stateRecord);
      final nominal = original.worldPose(job.frame);
      final joints = flat.joints;
      final released = ["work-mount", "fixtureLeft-mount", "fixtureRight-mount"];
      if (joints == null || [for (id in released) if ([for (joint in joints) if (joint.id
        == id) joint].length == 1) id].length != released.length) {
        throw "Touch-registration test cannot release the fixture and side stops from their authored table mates";
      }
      flat.joints = [for (joint in joints) if (!released.contains(joint.id)) joint];
      generated.assemblyDefinition = flat;
      final displaced = AssemblyState(flat);
      for (coordinate in stateRecord.jointCoordinates) displaced.setJoint(coordinate.joint, coordinate.value);
      for (pose in stateRecord.rootPoses) displaced.setRootPose(pose.occurrence, pose.pose);
      final turn = materia.spatial.Quat.fromAxisAngle(materia.spatial.Vec3(0, 0, 1), Math.PI / 360);
      final rotation = turn.multiply(materia.spatial.Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw));
      final roots = materia.assembly.AssemblyDefinitionCodec.rootOccurrences(flat);
      final fixtureRoots = ["work/plate", "fixtureLeft", "fixtureRight"];
      for (rootId in fixtureRoots) {
        if (!roots.exists(rootId))
          throw 'Touch-registration test cannot identify movable fixture root "$rootId"';
      }
      final movedFrame = AssemblyFrame(nominal.x - 10, nominal.y + 7, nominal.z, rotation.x, rotation.y, rotation.z,
        rotation.w);
      final delta = AssemblyFrames.compose(movedFrame, AssemblyFrames.inverse(nominal));
      for (rootId in fixtureRoots) {
        displaced.setRootPose(rootId,
          AssemblyFrames.compose(delta, original.worldPose(rootId)));
      }
      generated.assemblyState = displaced.record();
      final knownPose = displaced.worldPose(job.frame);
      final scale = generated.metresPerUnit;
      final knownWork = materia.spatial.Transform3.from(materia.spatial.Vec3(knownPose.x * scale,
        knownPose.y * scale, knownPose.z * scale),
        materia.spatial.Quat(knownPose.qx, knownPose.qy, knownPose.qz, knownPose.qw));

      final session = ProjectDocumentSession(false);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      session.openGeneratedProject(generated, null);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'Displaced touch-registration cell builds on backend $backend: ${simulation.error}');
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final clock = simulation.activeSession();
      if (mission == null || clock == null) throw "Touch-registration cell has no live mission";
      var touched = false;
      while (!mission.finished && mission.failure == null && clock.simulationTime() < 900) {
        simulation.step();
        final snapshot = mission.robot.runtime.snapshot();
        for (index in 0...snapshot.sensors.length) {
          final frame = snapshot.sensors.get(index);
          if (frame.sensorId == sensors[0].id
            && frame.kind == "tool_contact" && frame.values.length == 1 && frame.values.get(0) == 1.0) {
            touched = true;
          }
        }
      }
      final evidence = mission.registeredWork.get(job.frame);
      check(mission.finished && mission.failure == null && mission.completed == 5 && touched && evidence != null,
        'Touch registration and named fastening complete on backend $backend: ${mission.failure}, time ${clock.simulationTime()}');
      if (evidence == null) throw "Touch-registration mission lost its accepted evidence";
      check(evidence.measurements.length == 6 && evidence.envelope.containsWorkFrame(evidence.rootWork),
        "Six typed observations and their remaining pose bounds authorize the measured work frame");
      for (measurement in evidence.measurements) {
        check(measurement.sensorId == sensors[0].id
          && measurement.sensorKind == "tool_contact"
          && measurement.coordinateFrame == mission.robot.rootLink && measurement.unit == "m"
          && measurement.sourceClockId != "unspecified" && measurement.uncertaintyMeters <= job.measurementError,
          "Accepted screwdriver touch retains its identified, fresh metric source record");
      }
      check(evidence.world.translation().sub(knownWork.translation()).norm() < 0.0005
        && evidence.world.rotation().angularDistance(knownWork.rotation()) < 0.002,
        "Registration follows the known translated and rotated fixture without editing nominal CAD");
      final firstJob = materia.process.screwdriving.SceneScrewInvocation
        .job(ScrewdrivingArtifact.invocation(missionDefinition.steps[1]),
        missionDefinition.steps);
      if (firstJob == null) throw "Touch-registration mission lost its first canonical fastening";
      check(MissionFastening.require(mission).runs.length == 4
        && MissionFastening.require(mission).runs[0].fastening == firstJob.fastening,
        "The first physical screw report preserves its named CAD fastening identity");
      println('Screwdriver touch registration passed on backend $backend');
    }
  }

  /** Buffered supply deposits each identified screw; pickup and tightening remain physical. */
  public static function checkScrewFeeder(_root:String):Void {
    final backendFilter = std.process.Environment.variable("PROJECT_SOURCE_FEEDER_BACKEND");
    final backends = if (backendFilter == "mujoco") [ApplicationSimulation.MUJOCO]
      else if (backendFilter == "deterministic") [ApplicationSimulation.DETERMINISTIC] else [
        ApplicationSimulation.MUJOCO,
        ApplicationSimulation.DETERMINISTIC
      ];
    final failureFilter = std.process.Environment.variable("PROJECT_SOURCE_FEEDER_FAILURE");
    final failures = if (failureFilter == "normal") [false] else if (failureFilter == "jam") [true] else [false, true];
    for (backend in backends) {
      for (jam in failures) {
        println('Screw feeder CAD: begin backend $backend, jam $jam');
        final generated = ScrewdrivingSceneFixture.loadFed();
        final definition = Present.of(generated.missions)[0];
        final feeders = definition == null ? null : ScrewdrivingArtifact.settings(definition).screwFeeders;
        if (definition == null || feeders == null || feeders.length != 1) {
          throw "Fed flange lost its one replenishing material path";
        }
        final jobs:Array<materia.process.screwdriving.SceneScrewDefinition.SceneScrew> = [];
        for (step in definition.steps) {
          final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
            definition.steps);
          if (job == null) throw "Fed flange lost its CAD fastening";
          jobs.push(job);
        }
        check(jobs.length == 4
          && [for (job in jobs) job.presenter].join(",")
          == "presenter/nest,presenter/nest,presenter/nest,presenter/nest",
          "All four CAD screws use the same replenished pickup nest");
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        defer {
          simulation.clear();
          session.dispose();
        }
        session.openGeneratedProject(generated, null);
        check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
          'Fed flange builds: ${simulation.error}');
        final mission = materia.process.session.MissionSessionProvider.player(simulation);
        final clock = simulation.activeSession();
        final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
        if (mission == null
          || clock == null || tools == null || ScrewdrivingTools.of(tools).screwFeeders.length != 1) {
          throw "Fed flange lost its live device";
        }
        final feeder = ScrewdrivingTools.of(tools).screwFeeders[0];
        var injected = false;
        final witnessed:Map<String, Bool> = [];
        while (!mission.finished && mission.failure == null && clock.simulationTime() < 600) {
          try simulation.step() catch (error:Exception) {
            println('Screw feeder step failed: backend=$backend, jam=$jam, time=${clock.simulationTime()}, '
              + 'step=${mission.stepIndex}, completed=${mission.completed}, deliveries=${feeder.model.deliveries}, '
              + 'delivered=${feeder.model.delivered}: $error');
            throw error;
          }
          final delivered = feeder.model.delivered;
          final feedback = feeder.model.reading();
          if (delivered != null && feedback != null && feedback.present) witnessed.set(delivered, true);
          if (jam && !injected && feeder.model.deliveries == 1 && feeder.model.delivered == null) {
            feeder.model.setJam(true);
            injected = true;
          }
        }
        if (jam) {
          check(injected && mission.failure != null && mission.failure.contains("jam")
            && feeder.model.deliveries == 1,
            "A physical pickup followed by a jam stops the next delivery with its diagnostic");
        }
        else {
          check(mission.finished && mission.failure == null && feeder.model.deliveries == 4,
            "One buffered delivery supplies each fastening");
          final results = MissionFastening.require(mission).results;
          check(results.length == 4, "Fed flange records all four results");
          for (job in jobs) {
            check(witnessed.exists(job.screw),
              "Each identified screw is sensed at the nest before pickup");
          }
          checkReferenceTighteningResults(results, definition.steps, "Feeding preserves its authored joint program");
          check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
            "Fed flange releases the final screw");
          check(simulation.reset() && feeder.model.deliveries == 0 && feeder.model.bulk() == 4,
            "Reset restores physical stock and its authored feeder inventory");
          for (_ in 0...10) simulation.step();
          final resetReading = feeder.model.reading();
          check(feeder.model.deliveries == 0 && resetReading != null && !resetReading.present,
            "Reset has no latent release and the sensed pickup nest is physically empty");
        }
        println('Screw feeder CAD: end backend $backend, jam $jam');
      }
    }
    final portable = SceneArtifact.decode(ScrewdrivingSceneFixture.exportFed());
    final work = Present.of(portable.missions)[0];
    final portableFeeders = work == null ? null : ScrewdrivingArtifact.settings(work).screwFeeders;
    check(portableFeeders != null && portableFeeders.length == 1 && portableFeeders[0].inventory.length == 4,
      "Portable fed flange retains one material path and all four inventory identities");
    if (backendFilter == null && failureFilter
      == null) {
      println("Screw feeder CAD passed on both backends with physical replenishment and jam diagnostics");
    }
    else {
      println("Selected screw feeder CAD cases passed");
    }
  }

  /** Air delivery reaches the actual tool socket; the arm never visits a remote pickup nest. */
  public static function checkBlowFeed(_root:String):Void {
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      for (failure in [
        "none",
        "damaged",
        "missing",
        "blocked",
        "nose-jam",
        "stop"
      ]) {
        println('Blow-feed CAD: begin backend $backend, $failure');
        final generated = ScrewdrivingSceneFixture.loadBlown();
        final work = Present.of(generated.missions)[0];
        final blowPaths = work == null ? null : ScrewdrivingArtifact.settings(work).blowFeeds;
        if (work == null || blowPaths == null || blowPaths.length != 1) {
          throw "Blown flange lost its receiving path";
        }
        for (step in work.steps) {
          final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
            work.steps);
          check(job != null && job.presenter == null && job.pickup == null,
            "Blown CAD jobs contain no remote presenter pose");
        }
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        defer {
          simulation.clear();
          session.dispose();
        }
        session.openGeneratedProject(generated, null);
        check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
          'Blown flange builds: ${simulation.error}');
        final mission = materia.process.session.MissionSessionProvider.player(simulation);
        final clock = simulation.activeSession();
        final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
        if (mission == null
          || clock == null || tools == null || ScrewdrivingTools.of(tools).blowFeeds.length != 1) {
          throw "Blown flange lost its live device";
        }
        final feeder = ScrewdrivingTools.of(tools).blowFeeds[0];
        final firstJob = materia.process.screwdriving.SceneScrewInvocation
          .job(ScrewdrivingArtifact.invocation(work.steps[0]), work.steps);
        if (firstJob == null) throw "Blown flange lost its first CAD fastening";
        final original = simulation.environmentObject("project:" + firstJob.screw);
        if (original == null) throw "Blown flange lost its first physical screw";
        if (failure == "missing") feeder.model.setTransitLoss(true);
        if (failure == "blocked") feeder.model.setBlocked(true);
        if (failure == "nose-jam") feeder.model.setNoseJam(true);
        var stopped = false;
        var damaged = false;
        final witnessed:Map<String, Bool> = [];
        var observedStep = -1;
        while (!mission.finished && mission.failure == null && clock.simulationTime() < 600) {
          if (mission.stepIndex != observedStep) {
            observedStep = mission.stepIndex;
            println('Blow-feed transition $observedStep at ${clock.simulationTime()}');
          }
          simulation.step();
          final reading = feeder.model.reading();
          final delivered = feeder.model.transport.delivered;
          if (reading != null && reading.present && delivered != null) witnessed.set(delivered, true);
          if (failure == "damaged" && !damaged) {
            if (ScrewdrivingTools.of(tools).drivers.length != 1) throw "Blown flange lost its screwdriver observer";
            final driver = ScrewdrivingTools.of(tools).drivers[0];
            final setup = @:privateAccess driver.setups.get(firstJob.slot);
            if (setup != null && setup.screw == original) {
              final priorWork = setup.work;
              setup.work = () -> priorWork() with {damagedLeadIn: true};
              damaged = true;
            }
          }
          if (failure == "stop" && !stopped && feeder.model.airOn) {
            simulation.stop();
            feeder.safe();
            stopped = true;
            for (_ in 0...100) feeder.poll(clock.simulationTime());
            check(!feeder.model.airOn && feeder.model.transport.deliveries == 0,
              "Stop during air delivery cancels release and retains stock");
            check(simulation.reset(), "Explicit cell reset recovers interrupted delivery");
            break;
          }
        }
        final currentScrew = MissionFastening.require(mission).screwing;
        final currentPhase = currentScrew == null ? "none" : '${@:privateAccess currentScrew.phase}';
        final currentResult = currentScrew?.tighteningResult;
        final screwDetail = currentResult == null ? "none"
          : 'outcome ${currentResult.outcome}, torque ${currentResult.torqueNm}, angle ${currentResult.angle}, cause ${Present.of(currentScrew).failure()}';
        if (failure == "none") {
          check(mission.finished && mission.failure == null && feeder.model.transport.deliveries == 4,
            'Blown flange tightens four delivered screws: ${mission.failure}, time ${clock.simulationTime()}, step ${mission.stepIndex}, phase ${currentPhase}, screw ${screwDetail}, deliveries ${feeder.model.transport.deliveries}, joints ${(@:privateAccess mission.robot).robot.description().joints.join(",")}, q ${(@:privateAccess mission.robot).runtime.snapshot().q.toArray()}');
          check(MissionFastening.require(mission).results.length == 4,
            "Blown flange records the unchanged qualified controller outcomes");
          checkReferenceTighteningResults(MissionFastening.require(mission).results,
            work.steps,
            "Blow feed preserves its authored joint program");
          check([for (id in witnessed.keys()) id].length == 4, "Every actual received body is witnessed at the tool");
          check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0
            && simulation.reset()
            && feeder.model.transport.bulk() == 4,
            "Blown inventory and physical poses reset together");
        } else if (failure == "damaged") {
          check(damaged && mission.finished
            && mission.failure == null && mission.completed == 4 && feeder.model.transport.deliveries == 4,
            'Rejected blow-fed screw is physically accounted before the next delivery: ${mission.failure}');
          check(MissionFastening.require(mission).runs.length == 4
            && MissionFastening.require(mission).runs[0].attempts.length == 2
            && MissionFastening.require(mission).runs[0].attempts[0].result.outcome
            == materia.robot.tool.ScrewdriverContract.CROSS_THREAD
            && MissionFastening.require(mission).runs[0].attempts[0].disposition
            == materia.process.screwdriving.FasteningRunReport.ScrewDisposition.Rejected
            && MissionFastening.require(mission).runs[0].installed() != firstJob.screw,
            "CAD reject-bin confirmation releases the exact delivered identity and installs its declared reserve");
          check([for (id in witnessed.keys()) id].length == 4
            && materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
            "All four primary screws have measured receipt and the recovered cell releases the tool");
        } else if (failure == "stop") check(stopped, "Stop case reaches actual metering before explicit recovery");
        else check(mission.failure != null
          && (if (failure == "missing") mission.failure.contains("receipt") else if (failure == "blocked")
          mission.failure.contains("blocked") else mission.failure.contains("nosepiece")) && !feeder.model.airOn,
          "Missing receipt, tube block and receiver jam stop with their own diagnosis");
        println('Blow-feed CAD: end backend $backend, $failure');
      }
    }
    final portable = SceneArtifact.decode(ScrewdrivingSceneFixture.exportBlown());
    final portablePaths = ScrewdrivingArtifact.settings(Present.of(portable.missions)[0]).blowFeeds;
    check(portablePaths != null && portablePaths.length == 1,
      "Portable CAD retains the receiving path");
    println("Blow-feed CAD passed on both backends with measured receipt, faults and explicit stop recovery");
  }

  /** The held screw's lead-in point against the live hole entry, as the screwdriver's engagement test sees it. */
  static function screwEntryError(driver:materia.process.screwdriving.simulation.SimulatedScrewdriver,
      pose:Null<materia.spatial.Transform3>):String {
    final setup:Null<materia.process.screwdriving.simulation.SimulatedScrewdriver.ScrewdriverSetup> =
      @:privateAccess driver.selected;
    if (setup == null || pose == null) return "none";
    final state = setup.work();
    final reference = materia.spatial.Transform3.from(materia.spatial.Vec3(state.head.x, state.head.y, state.head.z),
      materia.spatial.Quat(state.head.qx, state.head.qy, state.head.qz, state.head.qw));
    final screwPose = materia.spatial.Transform3.from(materia.spatial.Vec3(state.screwPose.x, state.screwPose.y,
      state.screwPose.z),
      materia.spatial.Quat(state.screwPose.qx, state.screwPose.qy, state.screwPose.qz, state.screwPose.qw));
    final actual = materia.spatial.Transform3.from(materia.spatial.Vec3(pose.x, pose.y, pose.z),
      materia.spatial.Quat(pose.qx, pose.qy, pose.qz, pose.qw));
    final lead = actual.compose(screwPose.inverse().compose(reference))
      .transformPointVec(reference.inverse().transformPointVec(materia.spatial.Vec3.fromArray(state.engagementPoint)));
    final error = lead.sub(materia.spatial.Vec3.fromArray(state.hole));
    final axis = materia.spatial.Vec3.fromArray(state.direction).normalized();
    final along = error.dot(axis);
    return 'along ${along * 1000} mm radial ${Math.sqrt(Math.max(0, error.dot(error) - along * along)) * 1000} mm';
  }

  /** MuJoCo contact wrenches must drive the first named CAD fastening into an offset hole. */
  public static function checkScrewEntrySearch(_root:String):Void {
    final forceCase = std.process.Environment.variable("PROJECT_SOURCE_FORCE_CASE");
    final offsets = if (forceCase == "nominal") [0.0] else if (forceCase == "offset") [0.001] else [0.0, 0.001];
    for (offsetMeters in offsets) {
      println('Force-search CAD: begin lateral offset ${offsetMeters*1000} mm');
      final forceProject = ScrewdrivingSceneFixture.loadForceSearch();
      final forceMission = Present.of(forceProject.missions)[0];
      final generated = ScrewdrivingSceneFixture.loadRegisteredForceSearch();
      final missionDefinition = Present.of(generated.missions)[0];
      final definition = generated.assemblyDefinition;
      final stateRecord = generated.assemblyState;
      if (missionDefinition == null || missionDefinition.steps.length != 5
        || missionDefinition.steps[0].kind != "findWork" || missionDefinition.steps[0].contactWork == null
        || forceMission == null || ScrewdrivingArtifact.settings(forceMission).screwEntrySearch == null
        || definition == null || stateRecord
        == null) {
        throw "Force-search cell lost its profile, registration step, four named fastenings or CAD assembly";
      }
      final carrierOccurrences = [for (occurrence in definition.occurrences) if (occurrence.id
        == "arm/tool/driver/carrier") occurrence];
      if (carrierOccurrences.length != 1) throw "Registered force-search cell lost its screwdriver carrier";
      final carrierDefinition = [for (component in definition.definitions) if (component.id
        == carrierOccurrences[0].definition) component];
      final carrierTcp = carrierDefinition.length
        != 1 ? [] : [for (connector in carrierDefinition[0].connectors) if (connector.name == "tcp") connector];
      if (carrierTcp.length != 1 || Math.abs(carrierTcp[0].frame.z - 100)
        > 1e-8) {
        throw "Registered force-search screwdriver nose reach is " + (carrierTcp.length
          == 1 ? '${carrierTcp[0].frame.z}' : "missing") + " mm; expected 100 mm to clear the robot wrist";
      }
      missionDefinition.steps = [missionDefinition.steps[0], missionDefinition.steps[1]];
      final candidateProfile = ScrewdrivingArtifact.settings(forceMission).screwEntrySearch;
      if (candidateProfile == null) throw "Force-search project lost its commissioned search profile";
      final profile:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch =
        candidateProfile;
      println('Force-search commissioned run bound: ${profile.maximumRunSeconds} s');
      final commissioned = ScrewdrivingArtifact.settings(missionDefinition);
      commissioned.screwEntrySearch = profile;
      missionDefinition.extensions = [ScrewdrivingArtifact.missionExtension(commissioned)];
      final forceSensors = forceProject.robotSensors
        == null ? [] : [for (sensor in forceProject.robotSensors) if (sensor.id == profile.sensor
        && sensor.kind == "force_torque") sensor];
      if (forceSensors.length != 1) throw "Force-search cell lost its unique mounted force/torque sensor";
      final robotSensors = generated.robotSensors;
      if (robotSensors == null) throw "Registered force-search cell lost its robot sensor declarations";
      final registeredForceSensors = [for (sensor in robotSensors) if (sensor.id == profile.sensor
        && sensor.kind == "force_torque") sensor];
      if (registeredForceSensors.length == 0) robotSensors.push(forceSensors[0]);
      else if (registeredForceSensors.length
        != 1) {
        throw 'Registered force-search cell has ${registeredForceSensors.length} copies of sensor "${profile.sensor}"';
      }

      final session = ProjectDocumentSession(false);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      defer {
        simulation.clear();
        session.dispose();
      }
      session.openGeneratedProject(generated, null);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'Registered force-search CAD builds with touch and wrench observers: ${simulation.error}');
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final clock = simulation.activeSession();
      if (mission == null || clock == null) throw "Force-search cell lost its live mission or session";
      var shifted = offsetMeters == 0.0;
      var searchPrepared = false;
      var observed:Null<materia.process.screwdriving.ForceGuidedScrewEntry> = null;
      var startedAt = 0.0;
      var settledAt:Null<Float> = null;
      final phases:Array<String> = [];
      var traceAt = 0.0;
      // Registration and the approach come first; once the search starts it has its own bound, then the tightening.
      while (!mission.finished && mission.failure == null
        && clock.simulationTime() < (observed == null ? 900.0 : startedAt + profile.maximumRunSeconds + 600.0)) {
        final registration = @:privateAccess mission.registeredWork.get("work/plate");
        if (!searchPrepared && registration != null) {
          var searchWorld = registration.world;
          if (offsetMeters > 0) {
            final workU = registration.world.transformVectorVec(materia.spatial.Vec3(1, 0, 0)).normalized();
            searchWorld =
              materia.spatial.Transform3.from(registration.world.translation().add(workU.scale(offsetMeters)),
              registration.world.rotation());
            shifted = true;
          }
          // Preserve the saved uncertainty budget for spiral planning after
          // registration; the offset case injects a residual inside that bound.
          final searchEnvelope = materia.process.perception.ContactPoseEnvelope(registration.envelope.nominalWork,
            registration.envelope.translationBound,
            registration.envelope.rotationBound,
            registration.envelope.measurementError);
          @:privateAccess mission.registeredWork.set("work/plate",
            {
              world: searchWorld,
              rootWork: registration.rootWork,
              envelope: searchEnvelope,
              measurements: registration.measurements
            });
          searchPrepared = true;
        }
        try simulation.step() catch (error:Exception) {
          final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
          if (tools != null && ScrewdrivingTools.of(tools).drivers.length == 1) {
            final driver = ScrewdrivingTools.of(tools).drivers[0];
            final supply = driver.supply;
            final selected = @:privateAccess driver.selected;
            final attached = driver.carried();
            final controls = supply?.controls();
            final names = ["work/flange/screw1", "work/flange/screw2", "work/flange/screw3", "work/flange/screw4"];
            var attachedName = "none";
            var selectedName = "none";
            for (name in names) {
              final object = simulation.environmentObject("project:" + name);
              if (object != null && object == attached) attachedName = name;
              if (object != null && selected != null && object == selected.screw) selectedName = name;
            }
            final screwing = MissionFastening.require(mission).screwing;
            println('Force-search observer failure step=${mission.stepIndex} time=${clock.simulationTime()} '
              + 'active=${screwing == null ? "none" : "" + @:privateAccess screwing.phase} '
              + 'slot=${controls == null ? -1 : controls.program} vacuum=${controls == null ? false : controls.vacuum} '
              + 'selected=$selectedName attached=$attachedName attachedFlag=${driver.physicalThreadAttached()} error=$error');
            final live:Simulation = Present.of(@:privateAccess simulation.simulation);
            final runtimes:Array<materia.robot.runtime.RobotRuntime> = @:privateAccess live.robots;
            if (runtimes.length > 0) {
              final missionRobot:AssemblyRobot = @:privateAccess mission.robot;
              for (contact in live.robotContacts(runtimes[0])) {
                if (contact.active) {
                  final otherParts =
                    [for (part in missionRobot.parts) if (part.linkIndex == contact.otherLink) part.id];
                  println('Force-search contact link=${contact.linkIndex} toolPiece=${contact.toolPieceIndex} '
                    + 'otherKind=${contact.otherKind} otherRobot=${contact.otherRobot} otherLink=${contact.otherLink} '
                    + 'object=${contact.otherObject} otherPiece=${contact.otherPieceIndex} otherParts=${otherParts.join(",")} '
                    + 'distance=${contact.distance} position=${contact.position.x},${contact.position.y},${contact.position.z} '
                    + 'force=${contact.force.x},${contact.force.y},${contact.force.z}');
                }
              }
            }
          }
          throw error;
        }
        final active = MissionFastening.require(mission).screwing;
        if (active != null && mission.stepIndex == 1) {
          final candidate:Null<materia.process.screwdriving.ScrewEntrySearch> = @:privateAccess active.entrySearch;
          if (candidate != null && (candidate is materia.process.screwdriving.ForceGuidedScrewEntry)) {
            final search:materia.process.screwdriving.ForceGuidedScrewEntry = candidate;
            if (observed == null) {
              observed = search;
              startedAt = clock.simulationTime();
            }
            final control = search.controller;
            final origin = search.origin;
            if (control != null
              && origin != null && (phases.length == 0 || phases[phases.length - 1] != '${control.phase}')) {
              phases.push('${control.phase}');
              final snapshot = search.servo.robot.snapshot();
              final tcp = search.servo.manipulator
                .tcpPose([for (index in search.servo.manipulator.jointIndices()) snapshot.positions.get(index)]);
              final moved = tcp.translation().sub(origin.translation());
              println('Force-search ${control.phase} at ${(clock.simulationTime() - startedAt).roundTo(2)} s: '
                + 'depth ${moved.dot(control.axisN) * 1000} mm of ${control.entryDepth * 1000}, lateral '
                + '${moved.dot(control.axisU) * 1000}, ${moved.dot(control.axisV) * 1000} mm, '
                + '${control.compressionN} N, peak ${search.peakForceN} N');
            }
            if (control != null
              && origin != null && std.process.Environment.variable("FORCE_SEARCH_TRACE") == "1"
              && clock.simulationTime() >= traceAt) {
              traceAt = clock.simulationTime() + 1.0;
              final snapshot = search.servo.robot.snapshot();
              final tcp = search.servo.manipulator
                .tcpPose([for (index in search.servo.manipulator.jointIndices()) snapshot.positions.get(index)]);
              final moved = tcp.translation().sub(origin.translation());
              final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
              var driver:Null<materia.process.screwdriving.simulation.SimulatedScrewdriver> = null;
              if (tools != null && ScrewdrivingTools.of(tools).drivers.length == 1)
                driver = ScrewdrivingTools.of(tools).drivers[0];
              var screwText = "none";
              var welded = false;
              final slide = search.feed;
              final feedJoint = slide == null ? 0.0 : snapshot.positions.get(slide.joint) * 1000;
              var armSpeed = 0.0;
              for (index in search.servo.manipulator.jointIndices()) {
                armSpeed = Math.max(armSpeed,
                  Math.abs(snapshot.velocities.get(index)));
              }
              if (driver != null) {
                welded = driver.welded();
                screwText = 'reading ${materia.project.CanonicalJson.write(driver.reading())} ';
                final screwBody = driver.carried();
                if (screwBody != null) {
                  final screwPose = @:privateAccess driver.simulation.objectPose(screwBody);
                  screwText +=
                    '${screwPose.x},${screwPose.y},${screwPose.z}, entry ${screwEntryError(driver, screwPose)}';
                }
              }
              println('Force-search trace ${(clock.simulationTime() - startedAt).roundTo(2)} s '
                + '${control.phase}: tcp depth ${moved.dot(control.axisN) * 1000} mm, lateral '
                + '${moved.dot(control.axisU) * 1000}, ${moved.dot(control.axisV) * 1000} mm, '
                + '${control.compressionN} N, welded $welded, feed joint $feedJoint mm, arm speed $armSpeed, '
                + 'trajectory ${snapshot.trajectoryActive}, screw $screwText');
              if (control.compressionN > 0.1) {
                final live:Simulation = Present.of(@:privateAccess simulation.simulation);
                final missionRobot:AssemblyRobot = @:privateAccess mission.robot;
                for (contact in live.robotContacts(missionRobot.runtime)) {
                  if (contact.active) {
                    println('  contact link=${contact.linkIndex} toolPiece=${contact.toolPieceIndex} '
                      + 'otherKind=${contact.otherKind} otherLink=${contact.otherLink} object=${contact.otherObject} '
                      + 'distance=${contact.distance} force=${contact.force.x},${contact.force.y},${contact.force.z}');
                  }
                }
              }
            }
            if (control != null && !search.running() && settledAt == null) settledAt = clock.simulationTime();
          }
        }
      }
      check(shifted, "The bounded registration estimate is biased before the first screwdriver approach");
      if (observed == null) throw 'Force-search mission never started its entry search: ${mission.failure}';
      final search:materia.process.screwdriving.ForceGuidedScrewEntry = observed;
      final control = search.controller;
      final origin = search.origin;
      final entry = search.measuredEntry;
      check(search.complete && search.failure == null && control != null && origin != null && entry != null,
        'Force search seats the screw within its commissioned bounds: ${search.failure}; phases ${phases.join(" > ")}, '
        + 'peak ${search.peakForceN} N, mission ${mission.failure}');
      final seconds = (settledAt ?? clock.simulationTime()) - startedAt;
      final touched:materia.process.screwdriving.ScrewEntryController = Present.of(control);
      // On the nominal axis the screw passes the clearance bore untouched; offset, it lands on the flange face and
      // must find the bore by searching it, under its commissioned force bound.
      check(search.peakForceN <= profile.maximumForceN
        && (offsetMeters == 0 || (touched.searches >= 1 && search.peakForceN >= profile.contactThresholdN)),
        'MuJoCo contact stays inside its commissioned force range: peak ${search.peakForceN} N, '
        + '${touched.searches} searched surfaces');
      check(mission.finished
        && mission.failure == null && MissionFastening.require(mission).runs.length == 1
        && MissionFastening.require(mission).results.length >= 1,
        'Force search hands the first CAD fastening to the qualified driver: ${mission.failure}, finished '
        + '${mission.finished}, step ${mission.stepIndex}, runs ${MissionFastening.require(mission).runs.length}, results '
        + '${MissionFastening.require(mission).results.length}, time ${clock.simulationTime()}');
      checkReferenceTighteningResults(MissionFastening.require(mission).results,
        missionDefinition.steps,
        "Force-search entry preserves its authored joint program");
      if (entry == null || origin == null) throw "Force search did not record its entry and origin";
      final seated:materia.spatial.Transform3 = entry;
      final start:materia.spatial.Transform3 = origin;
      final axes:materia.process.screwdriving.ScrewEntryController = Present.of(control);
      final delta = seated.translation().sub(start.translation());
      final lateral = Math.sqrt(Math.pow(delta.dot(axes.axisU), 2) + Math.pow(delta.dot(axes.axisV), 2));
      // The screw seats on the true hole axis, `offsetMeters` from where registration aimed, within the bore's play.
      check(Math.abs(lateral - offsetMeters) <= 0.0005,
        'The seated screw sits on the physical hole axis: ${lateral * 1000} mm from the aim, hole offset '
        + '${offsetMeters * 1000} mm');
      println('Force-search CAD: offset ${offsetMeters * 1000} mm seated in ${seconds.roundTo(2)} s, '
        + 'peak ${search.peakForceN} N, ${axes.searches} searched surfaces');
      println('Force-search CAD: end lateral offset ${offsetMeters*1000} mm');
    }
    if (forceCase
      == null) {
      println("Force-search CAD passed with measured MuJoCo contact and offset-hole tightening handover");
    }
    else {
      println("Selected force-search CAD case passed");
    }
  }

  /** Staged execution shares physical supplies and preserves the installed body's measured engagement. */
  public static function checkScrewdrivingStaged(_root:String):Void {
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      for (scenario in 0...5) {
        println('Screwdriving CAD: begin staged backend $backend, scenario $scenario');
        final generated = ScrewdrivingSceneFixture.loadStaged();
        final definition = Present.of(generated.missions)[0];
        if (definition == null
          || definition.steps.length != 8) {
          throw "Staged CAD cell needs four snug and four final passes";
        }
        final jobs:Array<materia.process.screwdriving.SceneScrewDefinition.SceneScrew> = [];
        for (index in 0...4) {
          final job = materia.process.screwdriving.SceneScrewInvocation
            .job(ScrewdrivingArtifact.invocation(definition.steps[index]), definition.steps);
          if (job == null) throw "Staged CAD cell lost a canonical job";
          jobs.push(job);
        }
        check([for (job in jobs) job.screw].join(",")
          == "work/flange/screw1,work/flange/screw3,work/flange/screw2,work/flange/screw4",
          "Snug follows the same CAD cross order as final");
        final first = jobs[0];
        final recovery = first.recovery;
        if (recovery == null) throw "Staged CAD cell lost its reserve supply";
        // The same explicitly weak test joint is qualified before both passes.
        // It seats at prevailing torque, then strips before the published final target.
        if (scenario == 2 || scenario == 3) first.simulation.stripTorque = 8;
        if (scenario >= 2) definition.steps = [definition.steps[0], definition.steps[4]];
        final count = scenario >= 2 ? 1 : 4;
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        defer {
          simulation.clear();
          session.dispose();
        }
        session.openGeneratedProject(generated, null);
        check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
          Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
          'Staged CAD cell builds: ${simulation.error}');
        final mission = materia.process.session.MissionSessionProvider.player(simulation);
        final clock = simulation.activeSession();
        if (mission == null || clock == null) throw "Staged CAD cell lost its live mission";
        final injected:Array<String> = [];
        var observedStep = -1;
        while (!mission.finished && mission.failure == null && clock.simulationTime() < 800) {
          if (mission.stepIndex != observedStep) {
            observedStep = mission.stepIndex;
            println('Staged screw transition $observedStep at ${clock.simulationTime()}');
            if (observedStep == count) {
              check(MissionFastening.require(mission).runs.length == count,
                "Every snug report is complete before the first final begins");
            }
          }
          simulation.step();
          if (scenario == 1 || scenario == 3 || scenario == 4) {
            final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
              throw "Staged CAD cell lost its observer";
            final setup = @:privateAccess ScrewdrivingTools.of(tools).drivers[0].setups.get(2);
            final identities = scenario == 4 ? [first.screw, recovery.replacement.screw] : [first.screw];
            for (identity in identities) {
              if (setup != null
                && setup.screw == simulation.environmentObject("project:" + identity) && !injected.contains(identity)) {
                final originalWork = setup.work;
                setup.work = () -> originalWork() with {damagedLeadIn: true};
                injected.push(identity);
              }
            }
          }
        }
        check(mission.finished && mission.failure == null && mission.completed == 2 * count,
          'Staged mission completes backend $backend scenario $scenario: ${mission.failure}, step ${mission.stepIndex}, time ${clock.simulationTime()}');
        check(MissionFastening.require(mission).runs.length == 2 * count, "Both stages retain their own reports");
        check(injected.length == (if (scenario == 4) 2 else if (scenario == 1 || scenario == 3) 1 else 0),
          "Snug damage targets only the exact intended bodies");
        for (index in 0...count) {
          final job = jobs[index];
          final snug = MissionFastening.require(mission).runs[index];
          final finalPass = MissionFastening.require(mission).runs[index + count];
          check(snug.fastening == job.fastening && finalPass.fastening == job.fastening
            && snug.pass == materia.process.screwdriving.FasteningRunReport.FasteningPass.SnugPass
            && finalPass.pass == materia.process.screwdriving.FasteningRunReport.FasteningPass.FinalPass
            && snug.finished && finalPass.finished && snug.fault == null && finalPass.fault == null,
            "Reports identify each CAD connection and distinguish snug from final");
          if (scenario == 4) {
            check(snug.failed && snug.attempts.length == 2 && snug.installed() == null && finalPass.failed
              && finalPass.skipped != null && finalPass.attempts.length == 0 && finalPass.installed() == null,
              "Exhausted snug explicitly skips final without invented measurements or another body");
          } else {
            final seated = snug.attempts[snug.attempts.length - 1];
            check(!snug.failed && seated.result.outcome == materia.robot.tool.ScrewdriverContract.OK
              && seated.result.torqueNm == job.simulation.prevailingTorque,
              "Snug stops at the actual head seat with prevailing torque");
            final continued = finalPass.attempts[0];
            check(continued.screw == snug.installed() && continued.result.angle > seated.result.angle,
              "Final recontacts the actual installed body and retains cumulative angle from snug");
            check(snug.attempts.length == (index == 0 && (scenario == 1 || scenario == 3) ? 2 : 1),
              "Only the intended snug failure consumes its reserve");
            if (scenario == 2 || scenario == 3) {
              check(finalPass.failed
                && finalPass.attempts.length == (scenario == 2 ? 2 : 1) && finalPass.installed() == null,
                "Final shares the one reserve across passes and reports exhaustion without a third supply");
              for (attempt in finalPass.attempts) {
                check(attempt.result.outcome
                  == materia.robot.tool.ScrewdriverContract.STRIPPED
                  && attempt.disposition == materia.process.screwdriving.FasteningRunReport.ScrewDisposition.Rejected,
                  "Every final NOK is measured and its actual body is rejected");
              }
            } else {
              check(!finalPass.failed
                && finalPass.attempts.length == 1
                && continued.result.outcome == materia.robot.tool.ScrewdriverContract.OK
                && Math.abs(continued.result.torqueNm - job.program.targetTorque) < 1e-8,
                "Final reaches the unchanged published torque using its retained joint");
              final installed = finalPass.installed();
              if (installed == null) throw "Final report lost its installed body";
              final body = simulation.environmentObject("project:" + installed);
              check(body != null && mission.assemblyParts.get("project:" + job.frame).carries(body),
                "The exact threaded fixture owns the final installed body");
              final actual = mission.assemblyParts.get("project:" + installed).pose();
              final live = mission.assemblyParts.get("project:" + job.frame).pose();
              final socket = AssemblyFrames.compose(AssemblyFrame(actual.position[0], actual.position[1],
                actual.position[2], actual.rotation[0], actual.rotation[1], actual.rotation[2], actual.rotation[3]),
                job.socket);
              final seat = AssemblyFrames.compose(AssemblyFrame(live.position[0], live.position[1],
                live.position[2],
                live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]),
                job.seat);
              final offset = AssemblyFrames.compose(AssemblyFrames.inverse(seat), socket);
              check(Math.sqrt(offset.x * offset.x + offset.y * offset.y) <= job.simulation.leadInMm / 1000
                && Math.abs(offset.z) < 0.00015,
                'Final installed screw "$installed" remains on its actual CAD seat: ${materia.project.CanonicalJson.write(offset)}');
            }
          }
        }
        check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
          "Staged completion leaves no screw on the bit");
        if (scenario > 0) {
          for (_ in 0...100) simulation.step();
          final bin = mission.assemblyParts.get("project:reject/floor").pose();
          for (report in MissionFastening.require(mission).runs) {
            for (attempt in report.attempts) {
              if (attempt.disposition
                == materia.process.screwdriving.FasteningRunReport.ScrewDisposition.Rejected) {
                final rejectedBody = simulation.environmentObject("project:" + attempt.screw);
                if (rejectedBody == null) throw "Rejected staged screw lost its actual body";
                final dropped = mission.simulation.objectPose(rejectedBody);
                check(Math.abs(dropped.x - bin.position[0]) < 0.036 && Math.abs(dropped.y - bin.position[1]) < 0.036
                  && dropped.z > bin.position[2] && dropped.z < bin.position[2] + 0.06,
                  'Actual rejected staged screw "${attempt.screw}" rests inside the physical bin: ${materia.project.CanonicalJson.write(dropped)}');
              }
            }
          }
        }
        println('Screwdriving CAD: end staged backend $backend, scenario $scenario');
      }
    }
    final portable = SceneArtifact.decode(ScrewdrivingSceneFixture.exportStaged());
    final mission = Present.of(portable.missions)[0];
    final flags = portable.project;
    check(mission != null && mission.steps.length == 8 && flags != null && flags.dynamicParts.length == 8,
      "Portable staged CAD keeps eight passes and exactly eight distinct supplies");
    println("Screwdriving staged assembly passed on both backends with retained engagement and shared replacement recovery");
  }

  public static function checkScrewdrivingOne(_root:String, virtualNutrunner:Bool = false):Void {
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      for (absent in [false, true]) {
        if (virtualNutrunner) println('Virtual nutrunner CAD: begin backend $backend, absent $absent');
        else println('Screwdriving CAD: begin backend $backend, absent $absent');
        final generated = ScrewdrivingSceneFixture.loadOne();
        final work = Present.of(generated.missions)[0];
        if (work == null || work.steps.length != 1) throw "Drive-one CAD must publish one mission step";
        final authoredMission = virtualNutrunner ? materia.project.CanonicalJson.write(work) : null;
        final step = work.steps[0];
        final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          work.steps);
        if (job == null) throw "Drive-one CAD lost its named screw packet";
        final assembly = requiredAssemblyDefinition(generated.assemblyDefinition);
        final screws = [for (item in assembly.occurrences) if (item.id == job.screw) item];
        if (screws.length != 1) throw "Drive-one CAD lost its identified screw occurrence";
        final screwComponents = [for (item in assembly.definitions) if (item.id == screws[0].definition) item];
        if (screwComponents.length != 1) throw "Drive-one CAD lost its screw component";
        final screwPieces = screwComponents[0].collisionHulls;
        check(screwPieces != null && screwPieces.length > 1,
          "The CAD screw retains separate head, socket and shank collision pieces");
        if (std.process.Environment.variable("SCREWDRIVING_TRACE") == "1")
          println("Screwdriving CAD job: " + materia.project.CanonicalJson.write(job));
        check(step.kind == "screw" && job.screw == "work/flange/screw1"
          && job.frame == "work/plate" && job.leadMm == 1 && job.program.targetTorque == 9.9
          && job.program.targetTorqueSource == "simulation-reference:robot-screwdriver/M6",
          "The M6 reference fastening supplies its lead and explicitly authored simulation target");
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.virtualNutrunner = virtualNutrunner;
        simulation.setBackend(backend);
        {
          defer {
            simulation.clear();
            session.dispose();
          }
          session.openGeneratedProject(generated, null);
          check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
            Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
            'Drive-one CAD builds: ${simulation.error}');
          final mission = materia.process.session.MissionSessionProvider.player(simulation);
          final clock = simulation.activeSession();
          final body = simulation.environmentObject("project:" + job.screw);
          if (mission == null
            || clock == null || body == null) {
            throw "Drive-one CAD lost its mission or identified free screw";
          }
          if (absent) {
            final before = mission.simulation.objectPose(body);
            body.setPoseForNextTick(materia.spatial.Transform3(before.x + 0.1,
              before.y,
              before.z,
              before.qx,
              before.qy,
              before.qz,
              before.qw));
          }
          var traceAt = 0.0;
          while (!mission.finished && mission.failure == null && clock.simulationTime() < 180) {
            simulation.step();
            if (std.process.Environment.variable("SCREWDRIVING_TRACE") == "1" && clock.simulationTime() >= traceAt) {
              final readings = [for (robot in simulation.snapshot().robots()) for (frame in robot.sensors
                .toArray()) if (frame.kind == materia.robot.tool.ScrewdriverContract.SENSOR_KIND)
                frame.values.toArray()];
              final arm = @:privateAccess mission.robot;
              final contacts =
                [for (contact in mission.simulation.robotContacts(arm.runtime)) if (contact.active) contact];
              println("Screwdriving CAD trace: " + materia.project.CanonicalJson.write({
                time: clock.simulationTime(),
                body: mission.simulation.objectPose(body),
                readings: readings,
                contacts: contacts,
                joints: [for (i in 0...arm.model.joints.length) arm.robot.snapshot().positions.get(i)],
                physical: [for (i in 0...arm.model.joints.length) {
                  id: arm.model.joints[i].id,
                  position: mission.simulation.jointSample(arm.parts[0].robotIndex, i).get_position()
                }]
              }));
              traceAt += 0.5;
            }
          }
          if (mission.failure != null && !absent) {
            final frames = [for (robot in simulation.snapshot().robots()) for (frame in robot.sensors.toArray())
              if (frame.sensorId == job.presentSensor
              || frame.kind == materia.robot.tool.ScrewdriverContract.SENSOR_KIND) {
                id: frame.sensorId, values: frame.values.toArray()
              }];
            println("Screwdriving CAD diagnostic: " + materia.project.CanonicalJson.write({
              body: mission.simulation.objectPose(body),
              presenter: mission.assemblyParts.get("project:" + job.presenter).pose(),
              pickup: job.pickup,
              sensors: frames
            }));
          }
          final results = MissionFastening.require(mission).results;
          if (virtualNutrunner) {
            check(materia.project.CanonicalJson.write(work) == authoredMission,
              "The RKD6 nutrunner executes the unchanged authored SD6 mission");
            final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
              throw "Virtual nutrunner lost its mounted tool";
            final driver = ScrewdrivingTools.of(tools).drivers[0];
            check((driver.supply is materia.process.screwdriving.simulation.VirtualNutrunnerSupply),
              "The CAD spindle uses the actual RKD6 supply");
            final installed:materia.process.screwdriving.simulation.SimulationScrewdriverSupply =
              Present.of(driver.supply);
            final supply = cast(installed, materia.process.screwdriving.simulation.VirtualNutrunnerSupply);
            check(Int64.compare(@:privateAccess supply.sequence, Int64.ofInt(0)) > 0,
              "The unchanged mission receives real seven-value SENSOR6 acquisitions");
            final toolIndex = @:privateAccess supply.robotIndex;
            final acquired = mission.simulation.virtualDeviceSensor(toolIndex, 0).get_sample();
            final physical = mission.simulation.jointSample(toolIndex, @:privateAccess driver.spindleJoint);
            final defaults = materia.robot.runtime.VirtualDeviceOptions();
            final phaseNs = Int64.toFloat(defaults.offsetTicks) * 1e9 / Int64.toFloat(defaults.tickHz);
            final acquisitionNs = Int64.toFloat(acquired.get_sequence())
              * mission.simulation.fixedTimestepSeconds * 1e9;
            check(acquired.get_value_count() == 7
              && Math.abs(Int64.toFloat(acquired.get_source_timestamp_ns()) - phaseNs - acquisitionNs) < 1.0,
              "SENSOR6 retains the physical acquisition tick and the actual board oscillator phase");
            check(Int64.compare(acquired.get_sequence(),
              physical.get_step_index()) <= 0 && physical.get_simulation_time() - acquisitionNs * 1e-9
              < materia.process.screwdriving.ScrewdriverFrames.MAXIMUM_SILENCE,
              "UART feedback is a completed fresh physical acquisition, not a restamped host value");
            final arm = @:privateAccess mission.robot;
            var rejected = false;
            try mission.simulation.jointSample(toolIndex, arm.blueprint.jointCount) catch (_:Exception) rejected = true;
            check(rejected, "Physical joint queries reject an undeclared joint");
          }
          check(results.length == 1 && results[0].fastening == job.fastening,
            'The measured result names the actual fastening: ${mission.failure}');
          if (absent) {
            check(mission.failure != null && results[0].outcome == materia.robot.tool.ScrewdriverContract.NO_SCREW,
              'The emptied physical nest reports no screw: ${mission.failure}');
          } else {
            // SENSOR6 carries each value as an f32, so the board reports the f32 nearest the authored target.
            final targetTorque:Float = virtualNutrunner ? cast(job.program.targetTorque, Float32)
              : job.program.targetTorque;
            check(mission.finished && mission.failure == null
              && results[0].outcome == materia.robot.tool.ScrewdriverContract.OK
              && Math.abs(results[0].torqueNm - targetTorque) < 1e-8 && results[0].angle > 2 * Math.PI,
              'The real M6 reaches its target and completes retract on backend $backend: ${mission.failure}, finished ${mission.finished}, result ${materia.project.CanonicalJson.write(results[0])}');
            for (_ in 0...50) simulation.step();
            final screw = mission.assemblyParts.get("project:" + job.screw);
            final fixture = mission.assemblyParts.get("project:" + job.frame);
            final actual = screw.pose();
            final live = fixture.pose();
            final socket = AssemblyFrames.compose(AssemblyFrame(actual.position[0], actual.position[1],
              actual.position[2], actual.rotation[0], actual.rotation[1], actual.rotation[2], actual.rotation[3]),
              job.socket);
            final seat = AssemblyFrames.compose(AssemblyFrame(live.position[0], live.position[1], live.position[2],
              live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]),
              job.seat);
            final offsetX = socket.x - seat.x;
            final offsetY = socket.y - seat.y;
            check(Math.sqrt(offsetX * offsetX + offsetY * offsetY) <= job.simulation.leadInMm / 1000
              && Math.abs(socket.z - seat.z) < 0.00015 && fixture.carries(body)
              && materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
              'The M6 remains on its CAD seat after vacuum release, retraction and gravity: socket ${materia.project.CanonicalJson.write(socket)}, seat ${materia.project.CanonicalJson.write(seat)}');
            final visible = [for (pose in simulation.capturePresentationSnapshot().environment) if (pose.id
              == "project:" + job.screw) pose];
            final physical = mission.simulation.objectPose(body);
            check(visible.length == 1 && Math.abs(visible[0].position[0] - physical.x) < 1e-9
              && Math.abs(visible[0].position[1] - physical.y) < 1e-9 && Math.abs(visible[0].position[2] - physical.z)
              < 1e-9 && Math.abs(visible[0].rotation[0] - physical.qx) < 1e-9
              && Math.abs(visible[0].rotation[1] - physical.qy) < 1e-9 && Math.abs(visible[0].rotation[2] - physical.qz)
              < 1e-9 && Math.abs(visible[0].rotation[3] - physical.qw) < 1e-9,
              "The screw's runtime presentation carries the actual rotated body pose for its cosmetic-thread children");
          }
          if (virtualNutrunner) {
            final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
              throw "Shared process proof lost its actual CAD tool";
            final driver = ScrewdrivingTools.of(tools).drivers[0];
            final installed:materia.process.screwdriving.simulation.SimulationScrewdriverSupply =
              Present.of(driver.supply);
            final supply = cast(installed, materia.process.screwdriving.simulation.VirtualNutrunnerSupply);
            final vacuum = supply.controls().vacuum;
            final common =
              materia.process.screwdriving.ScrewdriverProcessDevice(materia.process
              .screwdriving.ChannelScrewdriverOutputs(driver.runtime,
              driver.channels),
              driver,
              driver.channels,
              job.slot);
            final actualFault = materia.process.screwdriving.ScrewdriverSensor.faultMessage(driver.reading().result);
            common.prepare();
            check(common.ready() == (actualFault == null) && common.fault() == actualFault,
              "The shared process boundary retains measured controller feedback without fabricating a presenter-failure NOK");
            common.apply([materia.robot.execution.FiredProcessEvent(Int64.ofInt(0),
              driver.channels.start,
              ProcessEventValue.Digital(false),
              Int64.ofInt(0),
              Int64.ofInt(0),
              0)]);
            common.safe();
            for (_ in 0...50) simulation.step();
            final controls = supply.controls();
            check(!common.ready()
              && !controls.start && !controls.reverse && controls.program == job.slot && controls.vacuum == vacuum,
              "Shared named process channels execute on RKD6 and controlled safe retains vacuum");
          }
        }
        if (virtualNutrunner) println('Virtual nutrunner CAD: end backend $backend, absent $absent');
        else println('Screwdriving CAD: end backend $backend, absent $absent');
      }
    }
    if (virtualNutrunner) println("Virtual nutrunner CAD: begin portable export");
    else println("Screwdriving CAD: begin portable export");
    final portable = SceneArtifact.decode(ScrewdrivingSceneFixture.exportOne());
    final flags = portable.project;
    final task = Present.of(portable.missions)[0];
    check(flags != null && flags.dynamicParts.length == 1 && flags.dynamicParts[0] == "work/flange/screw1"
      && task != null && task.steps.length == 1 && ScrewdrivingArtifact.invocation(task.steps[0]) != null,
      "The portable artifact retains the identified free screw and its CAD mission");
    if (virtualNutrunner) println("Virtual nutrunner CAD: end portable export");
    else println("Screwdriving CAD: end portable export");
    println("Screwdriving CAD mission passed on MuJoCo and the test backend, including the empty presenter");
  }
}
