package app;

import app.Present;
import app.ProjectSourceSuite.ProjectSourceCase;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cnc.controller.RobotCellAlarm;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.session.MissionFastening;
import materia.process.screwdriving.session.ScrewdrivingTools;
import materia.process.session.MissionPlayer;
import materia.process.session.SimulationAssemblyParts.SimulationAssemblyPart;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Exercises both controller programs against the actual free CAD bodies. */
@:access(materia.process.session.MissionPlayer) class PickPlaceFastenTests {
  static function printProgress(message:String):Void {
    println(message);
    _ = std.io.Stdio.stdout().flush();
  }
  // The aggregate and independently scheduled cases share this exact matrix.
  static final MATRIX_STAGES:Array<String> = [
    "housing",
    "full",
    "recovery",
    "supply",
    "fixture",
    "interruption",
    "interruption-full"
  ];

  public static function run(root:String):Void {
    final selected = std.process.Environment.variable("PICK_PLACE_STAGE");
    if (selected == null) {
      for (stage in MATRIX_STAGES) runSelected(root, stage);
    }
    else {
      runSelected(root, selected);
    }
  }

  public static function matrixCases():Array<ProjectSourceCase> {
    return [for (stage in MATRIX_STAGES) for (backend in [
      ApplicationSimulation.MUJOCO,
      ApplicationSimulation.DETERMINISTIC
    ]) matrixCase(stage,
      backend)];
  }

  static function matrixCase(stage:String, backend:Int):ProjectSourceCase {
    final name = backend == ApplicationSimulation.MUJOCO ? "mujoco" : "deterministic";
    return ProjectSourceCase.suite('screwdriver-pick-place-$stage-$name',
      materia.sim.SimulationRequirement.AtLeast(backend == ApplicationSimulation.MUJOCO
      ? materia.sim.SimulationFidelity.Physical : materia.sim.SimulationFidelity.Test,
      false),
      root -> runSelected(root, stage, backend));
  }

  static function runSelected(root:String, selected:Null<String>, ?backendOverride:Int):Void {
    final supplyFailure = selected == "supply";
    final fixtureFailure = selected == "fixture";
    final fullInterruption = selected == "interruption-full";
    final interruption = selected == "interruption" || fullInterruption;
    final stages = if (fullInterruption) [false] else if (selected == "housing"
      || supplyFailure || interruption) [true] else if (selected == "full" || fixtureFailure) [false] else [
        true,
        false
      ];
    final backendChoice = backendOverride == null
      ? std.process.Environment.variable("PICK_PLACE_BACKEND") : '$backendOverride';
    final backends = if (backendChoice
      == "0") [ApplicationSimulation.DETERMINISTIC] else if (backendChoice == "1") [ApplicationSimulation.MUJOCO] else [
        ApplicationSimulation.MUJOCO,
        ApplicationSimulation.DETERMINISTIC
      ];
    if (selected == "recovery") {
      for (backend in backends) checkHousingRecovery(root, backend);
      return;
    }
    if (selected == "unload") {
      for (backend in backends) checkUnload(root, backend);
      return;
    }
    for (housingOnly in stages) {
      for (backend in backends) {
        printProgress('Assembly cell: begin backend $backend, housing-only $housingOnly');
        final generated = PickPlaceFastenSceneFixture.loadCycle(housingOnly);
        final session = ProjectDocumentSession(false);
        final simulation = ApplicationSimulation(RobotWorld(),
          plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
        simulation.setBackend(backend);
        try {
          session.openGeneratedProject(generated, null);
          if (!simulation.rebuild(SensorConfiguration.of(session),
            session.scene, Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
            throw 'Assembly cell rebuild: ${simulation.error}';
          }
          final handling = materia.process.session.MissionSessionProvider.player(simulation, "handlingController");
          final fastening = materia.process.session.MissionSessionProvider.player(simulation, "fasteningController");
          final clock = simulation.activeSession();
          if (handling == null || fastening == null || clock == null)
            throw "Assembly cell lost its controller programs";
          if (supplyFailure) {
            final first = materia.process.screwdriving.SceneScrewInvocation
              .job(ScrewdrivingArtifact.invocation(fastening.mission.steps[1]),
              fastening.mission.steps);
            final reserve = first?.recovery;
            if (first == null
              || reserve == null) {
              throw "Supply failure needs its identified primary and replacement screws";
            }
            final missing = [first.screw, reserve.replacement.screw];
            for (index in 0...missing.length) {
              final name = missing[index];
              final object = simulation.environmentObject("project:" + name);
              if (object == null) throw 'Supply failure lost screw $name';
              object.setPoseForNextTick(materia.spatial.Transform3(3 + index * 0.1, 3, 0.3));
            }
          }
          final initialPlate = fastening.assemblyParts.get("project:work/plate");
          printProgress('Assembly plate carrier: environment=${simulation.environmentObject("project:work/plate") != null}, free=${initialPlate.freeObject}, pose=${materia.project.CanonicalJson.write(initialPlate.pose())}');
          var observedHandling = -1;
          var observedFastening = -1;
          final tracePeriodEnv = std.process.Environment.variable("PICK_PLACE_TRACE_PERIOD");
          var tracePeriod = tracePeriodEnv == null ? Math.NaN : Float.parse(tracePeriodEnv.trim()).unwrapOr(Math.NaN);
          if (!Math.isFinite(tracePeriod) || tracePeriod <= 0) tracePeriod = 10.0;
          var nextProgress = tracePeriod;
          var fixtureFaultInjected = false;
          var fasteningInterrupted = false;
          var physicalThreadStarts = 0;
          var threadAttached = false;
          while ((!handling.finished || !fastening.finished)
            && handling.failure == null && fastening.failure == null && clock.simulationTime() < 600) {
            if (interruption && !fasteningInterrupted && fastening.stepIndex == 1) {
              final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
              if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
                throw "Fastening interruption lost its tool observer";
              final measured = ScrewdrivingTools.of(tools).drivers[0].reading();
              if (measured.angle > 0.2 && measured.result == 0) {
                if (!simulation.emergencyStopRobot(fastening.robotId()))
                  throw "Fastening controller rejected targeted stop";
                for (_ in 0...20) {
                  simulation.step();
                  if (fastening.failure != null) break;
                }
                if (fastening.failure == null
                  || fastening.alarmCode != RobotCellAlarm.EmergencyStop || fastening.completed != 1 || handling.failure
                  != null) {
                  throw "Interrupted fastening must stop only its controller before completing the screw";
                }
                if (!simulation.canRetryFailedStep())
                  throw "One failed program of several must be offered for retry";
                if (!simulation.retryFailedStep()) throw "Interrupted fastening must accept local retry";
                for (_ in 0...20) {
                  simulation.step();
                  if (fastening.failure == null) break;
                }
                if (fastening.failure != null || fastening.completed
                  != 1) {
                  throw 'Interrupted fastening must retry its owning step: ${fastening.failure}';
                }
                fasteningInterrupted = true;
                printProgress('Assembly fastening interrupted and retried at ${clock.simulationTime()}');
              }
            }
            if (fixtureFailure && !fixtureFaultInjected
              && handling.stepIndex == 3
              && !materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation)
              .contains("project:work/plate")) {
              final plate = simulation.environmentObject("project:work/plate");
              final presence = @:privateAccess handling.missionInput("fixture-present");
              final detected = presence != null && (switch presence {
                case Digital(value):
                  value;
                case _:
                  false;
              });
              // Remove the released, detected plate before the fixture wait consumes that presence.
              if (plate != null && detected) {
                plate.setPoseForNextTick(materia.spatial.Transform3(3, 3, 0.3));
                fixtureFaultInjected = true;
                printProgress('Assembly fixture plate removed at ${clock.simulationTime()}');
              }
            }
            if (observedHandling != handling.stepIndex || observedFastening != fastening.stepIndex) {
              observedHandling = handling.stepIndex;
              observedFastening = fastening.stepIndex;
              printProgress('Assembly cell transition H=$observedHandling F=$observedFastening at ${clock.simulationTime()}');
              if (std.process.Environment.variable("PICK_PLACE_TRACE") == "1") {
                for (name in [
                  "work/plate",
                  "work/flange/housing"
                ]) {
                  printProgress('Assembly transition body $name: ${materia.project.CanonicalJson.write(handling.assemblyParts.get("project:"+name).pose())}');
                }
              }
            }
            simulation.step();
            final physicalTools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            final attached = physicalTools != null
              && ScrewdrivingTools.of(physicalTools).drivers.length == 1
              && ScrewdrivingTools.of(physicalTools).drivers[0].physicalThreadAttached();
            if (attached && !threadAttached) physicalThreadStarts++;
            threadAttached = attached;
            if (clock.simulationTime() >= nextProgress) {
              printProgress('Assembly cell running H=${handling.stepIndex} F=${fastening.stepIndex} at ${clock.simulationTime()}');
              if (std.process.Environment.variable("PICK_PLACE_TRACE") == "1") {
                for (name in [
                  "work/plate",
                  "work/flange/housing"
                ]) {
                  printProgress('Assembly running body $name: ${materia.project.CanonicalJson.write(handling.assemblyParts.get("project:"+name).pose())}');
                }
              }
              final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
              if (tools != null) {
                for (driver in ScrewdrivingTools.of(tools).drivers)
                  printProgress('Assembly tool feedback: ${materia.project.CanonicalJson.write(driver.reading())}');
              }
              if (std.process.Environment.variable("PICK_PLACE_TRACE") == "1") {
                final snapshot = handling.robot.runtime.snapshot();
                printProgress('Assembly handling joints: ${materia.project.CanonicalJson.write(snapshot.q.toArray())}');
                for (frame in snapshot.sensors.toArray()) {
                  if (frame.sensorId.contains("gripper"))
                    printProgress('Assembly handling sensor ${frame.sensorId}: ${[for (i in 0...frame.values.length) frame.values.get(i)]}');
                }
              }
              nextProgress += tracePeriod;
            }
          }
          if (fixtureFailure) {
            if (!fixtureFaultInjected || handling.failure == null || handling.stepIndex != 4
              || fastening.failure != null || fastening.completed != 0
              || MissionFastening.require(fastening).runs.length
              != 0) {
              throw 'Unready fixture must stop at measured fixture presence before part-ready: ${handling.failure}';
            }
            printProgress('Assembly fixture-not-ready passed backend $backend');
            simulation.dispose();
            session.dispose();
            continue;
          }
          if (supplyFailure) {
            if (handling.failure != null
              || fastening.failure == null || fastening.stepIndex != 1 || fastening.completed != 1 || handling.finished
              || fastening.finished
              || [for (report in MissionFastening.require(fastening).runs) if (report.installed() != null) report]
              .length
              != 0) {
              throw 'Missing screw supply must stop before accepted fastening: H=${handling.failure}, F=${fastening.failure}, step=${fastening.stepIndex}';
            }
            final fastened = @:privateAccess handling.missionInput("fastened");
            if (fastened == null || !(switch fastened {
              case Digital(value):
                !value;
              case _:
                false;
            })) {
              throw "Missing screw supply must never assert the wired fastened output";
            }
            printProgress('Assembly screw-supply failure passed backend $backend');
            simulation.dispose();
            session.dispose();
            continue;
          }
          if (!handling.finished || !fastening.finished || handling.failure != null || fastening.failure != null) {
            final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
            if (tools != null) {
              for (driver in ScrewdrivingTools.of(tools).drivers)
                printProgress('Assembly failure screwdriver: ${materia.project.CanonicalJson.write(driver.reading())}');
            }
            for (name in ["work/plate",
              "work/flange/housing"]) {
              printProgress('Assembly failure body $name: ${materia.project.CanonicalJson.write(handling.assemblyParts.get("project:"+name).pose())}');
            }
            for (frame in handling.robot.runtime.snapshot().sensors.toArray()) {
              if (frame.sensorId.contains("gripper"))
                printProgress('Assembly failure sensor ${frame.sensorId}: ${[for (i in 0...frame.values.length) frame.values.get(i)]}');
            }
            printProgress('Assembly failure contacts: ${materia.project.CanonicalJson.write(handling.simulation.robotContacts(handling.robot.runtime))}');
            throw 'Assembly cell incomplete on backend $backend at ${clock.simulationTime()}: handling step ${handling.stepIndex} ${handling.failure}; fastening step ${fastening.stepIndex} ${fastening.failure}';
          }
          if (MissionFastening.require(fastening).runs.length != 4
            || [for (report in MissionFastening.require(fastening).runs) if (!report.finished || report.failed
            || report.installed()
            == null) report].length > 0) {
            throw "Assembly cell needs four accepted, identified installed screws";
          }
          if (interruption && !fasteningInterrupted) throw "Interruption check must stop an actually rotating screw";
          if (physicalThreadStarts
            < 4) {
            throw 'Assembly cell must engage at least four physical screw threads, observed $physicalThreadStarts';
          }
          final plate = fastening.assemblyParts.get("project:work/plate");
          final housing = simulation.environmentObject("project:work/flange/housing");
          if (housing == null
            || !plate.carries(housing)) {
            throw "The completed housing must be retained on its named plate";
          }
          for (report in MissionFastening.require(fastening).runs) {
            final screw = simulation.environmentObject("project:" + report.installed());
            if (screw == null || !plate.carries(screw)) throw "Every installed screw must travel with the plate";
          }
          if (!housingOnly) checkOutfeed(handling);
          printProgress('Assembly cell passed backend $backend, housing-only $housingOnly at ${clock.simulationTime()}');
          simulation.dispose();
          session.dispose();
        } catch (error:Exception) {
          simulation.dispose();
          session.dispose();
          throw error;
        }
      }
    }
  }

  static function checkOutfeed(handling:MissionPlayer):Void {
    final actual = handling.assemblyParts.get("project:work/plate").pose();
    final seat = handling.assemblyParts.get("project:outfeedTray/seat-r0-c0-x-1-y-1");
    final frame = seat.pose();
    final target = AssemblyFrames.compose(AssemblyFrame(frame.position[0], frame.position[1], frame.position[2],
      frame.rotation[0], frame.rotation[1], frame.rotation[2], frame.rotation[3]),
      handling.assemblyParts.connectorFrame(seat.id, "seat"));
    final dx = actual.position[0] - target.x;
    final dy = actual.position[1] - target.y;
    final dz = actual.position[2] - target.z;
    final error = Math.sqrt(dx * dx + dy * dy + dz * dz);
    printProgress('Outfeed measured error ${error*1000} mm: actual=${materia.project.CanonicalJson.write(actual)}, target=${materia.project.CanonicalJson.write(target)}');
    if (error > 0.001) throw "The completed assembly must occupy the measured outfeed pocket";
  }

  /** Diagnostic only: commission handling of the CAD-seated rigid assembly without claiming fastening acceptance. */
  static function checkUnload(_root:String, backend:Int):Void {
    final generated = PickPlaceFastenSceneFixture.loadCycle(false);
    final programs = Present.of(generated.missions);
    final handler =
      [for (program in Present.of(programs)) if (program.controllerId == "handlingController") program][0];
    final fastener = [for (program in programs) if (program.controllerId == "fasteningController") program][0];
    final jobs =
      [for (step in fastener.steps) if (ScrewdrivingArtifact.invocation(step) != null)
      materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
      fastener.steps)];
    var unload = -1;
    for (index in 0...handler.steps.length) {
      final step = handler.steps[index];
      if (step.kind == "pick" && step.at != null && step.at.occurrence == "work/plate") unload = index;
    }
    if (unload < 0 || jobs.length != 4) throw "Unload diagnostic lost its CAD assembly or handling route";
    handler.steps = handler.steps.slice(unload);
    generated.missions = [handler];
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend);
    defer {
      simulation.dispose();
      session.dispose();
    }
    session.openGeneratedProject(generated, null);
    if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
      throw 'Unload rebuild: ${simulation.error}';
    }
    final mission = materia.process.session.MissionSessionProvider.player(simulation, "handlingController");
    final clock = simulation.activeSession();
    if (mission == null || clock == null) throw "Unload diagnostic lost its controller";
    simulation.stop();
    final seat = @:privateAccess mission.handling.liveConnectorFrame({occurrence: "table", connector: "plateSeat"});
    final plate = mission.assemblyParts.get("project:work/plate");
    final housing = mission.assemblyParts.get("project:work/flange/housing");
    function stage(part:SimulationAssemblyPart,
        origin:AssemblyFrame):Void {
      final body = AssemblyFrames.compose(origin,
        AssemblyFrames.translation(part.center[0], part.center[1], part.center[2]));
      part.freeBody().teleport(materia.spatial.Transform3(body.x, body.y, body.z, body.qx, body.qy, body.qz, body.qw));
    }
    stage(plate, seat);
    final housingSeat = mission.assemblyParts.connectorFrame(plate.id, "housingSeat");
    stage(housing,
      AssemblyFrames.compose(seat, AssemblyFrames.translation(housingSeat.x, housingSeat.y, housingSeat.z)));
    plate.retainRigid(housing.freeBody());
    for (job in jobs) {
      if (job == null) throw "Unload diagnostic lost a screw identity";
      final screw = mission.assemblyParts.get("project:" + job.screw);
      stage(screw,
        AssemblyFrames.compose(AssemblyFrames.compose(seat, job.seat), AssemblyFrames.inverse(job.socket)));
      plate.retainRigid(screw.freeBody());
    }
    printProgress('Unload diagnostic begins backend $backend at ${materia.project.CanonicalJson.write(plate.pose())}');
    final tracing = std.process.Environment.variable("PICK_PLACE_TRACE") == "1";
    if (tracing) printProgress('Unload plate object ${plate.freeBody().handle.rawValue}');
    final diagnosticTools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
    if (tracing && diagnosticTools != null) {
      for (entry in diagnosticTools.objectsByScene())
        printProgress('Unload object ${entry.object.handle.rawValue}: ${entry.id}');
    }
    var nextTrace = 0.25;
    while (!mission.finished && mission.failure == null && clock.simulationTime() < 60) {
      simulation.step();
      if (tracing && clock.simulationTime() >= nextTrace && mission.stepIndex <= 1) {
        final snapshot = mission.robot.runtime.snapshot();
        final jaw = [for (index in 0...mission.robot.model.joints.length)
          if (mission.robot.model.joints[index].name.contains("gripperB/jaw")) {
            name: mission.robot.model.joints[index].name, q: snapshot.q.get(index)
          }];
        final bits = [for (frame in snapshot.sensors.toArray()) if (frame.sensorId.contains("gripperB")) {
          name: frame.sensorId, value: frame.values.length == 0 ? -1.0 : frame.values.get(0)
        }];
        final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
        if (tools != null) {
          for (gripper in tools.grippers) {
            if (gripper.graspSensor.contains("gripperB")) {
              final contacts = [for (contact in mission.simulation.robotContacts(gripper.runtime)) if (contact.active
                && gripper.contactLinks.contains(contact.linkIndex)) {
                  link: contact.linkIndex,
                  object: contact.otherObject, distance: contact.distance, force: contact.force.toArray()
                }];
              printProgress('Unload trace step=${mission.stepIndex} ${clock.simulationTime()} plate=${materia.project.CanonicalJson.write(plate.pose())} jaws=${materia.project.CanonicalJson.write(jaw)} sensors=${materia.project.CanonicalJson.write(bits)} contacts=${materia.project.CanonicalJson.write(contacts)}');
            }
          }
        }
        nextTrace += 0.25;
      }
    }
    if (!mission.finished || mission.failure != null) {
      final tcp = @:privateAccess mission.toolContact("handling/tool/gripperB/body.close");
      printProgress('Unload diagnostic plate=${materia.project.CanonicalJson.write(plate.pose())}, TCP=${tcp.toArray()}');
      for (frame in mission.robot.runtime.snapshot().sensors.toArray()) {
        if (frame.sensorId.contains("gripperB"))
          printProgress('Unload diagnostic ${frame.sensorId}: ${[for (i in 0...frame.values.length) frame.values.get(i)]}');
      }
      throw 'Unload diagnostic failed at step ${mission.stepIndex}: ${mission.failure}';
    }
    if (!plate.carries(housing.freeBody())) throw "Unload diagnostic detached the housing";
    for (job in jobs) {
      if (job != null && !plate.carries(mission.assemblyParts.get("project:"
        + job.screw).freeBody())) {
        throw "Unload diagnostic detached an installed screw";
      }
    }
    checkOutfeed(mission);
    printProgress('Unload diagnostic passed backend $backend at ${clock.simulationTime()}');
  }

  /** Recover the actual controller and measured pocket wait, without a machine-reset output. */
  static function checkHousingRecovery(_root:String, backend:Int):Void {
    final generated = PickPlaceFastenSceneFixture.loadCycle(true);
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend);
    defer {
      simulation.dispose();
      session.dispose();
    }
    session.openGeneratedProject(generated, null);
    if (!simulation.rebuild(SensorConfiguration.of(session),
      session.scene, Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
      throw 'Housing recovery rebuild: ${simulation.error}';
    }
    final handling = materia.process.session.MissionSessionProvider.player(simulation, "handlingController");
    final fastening = materia.process.session.MissionSessionProvider.player(simulation, "fasteningController");
    final clock = simulation.activeSession();
    final housing = simulation.environmentObject("project:work/flange/housing");
    if (handling == null || fastening == null
      || clock == null || housing == null) {
      throw "Housing recovery lost its controllers or identified housing";
    }
    final original = handling.simulation.objectPose(housing);
    housing.setPoseForNextTick(materia.spatial.Transform3(3, 3, 0.3));
    simulation.step();
    if (!simulation.emergencyStopRobot(handling.robotId())) throw "Handling controller rejected targeted stop";
    for (_ in 0...10) {
      simulation.step();
      if (handling.failure != null) break;
    }
    if (handling.failure == null || handling.alarmCode != RobotCellAlarm.EmergencyStop
      || fastening.failure != null) {
      throw "Targeted handling stop must fail only its own program";
    }
    final completed = handling.completed;
    if (!simulation.canRetryFailedStep())
      throw "One failed program of several must be offered for retry";
    if (!simulation.retryFailedStep()) throw "Robot-only handling stop must accept local retry";
    for (_ in 0...20) {
      simulation.step();
      if (handling.failure == null) break;
    }
    if (handling.failure != null
      || handling.completed != completed) {
      throw 'Local handling retry must preserve progress: ${handling.failure}';
    }
    var until = clock.simulationTime() + 15;
    while (handling.failure == null && clock.simulationTime() < until) simulation.step();
    if (handling.failure == null || handling.stepIndex != 1 || handling.completed != 1 || fastening.completed
      != 0) {
      throw 'Missing housing must stop at its measured pocket wait: ${handling.failure}, step ${handling.stepIndex}';
    }
    housing.setPoseForNextTick(original);
    if (!simulation.retryFailedStep()) throw "Restocked housing wait must accept retry";
    until = clock.simulationTime() + 2;
    while ((handling.failure != null || handling.stepIndex < 2) && clock.simulationTime() < until) simulation.step();
    if (handling.failure != null || handling.stepIndex != 2 || fastening.failure != null || fastening.completed
      != 0) {
      throw 'Restocked pocket must resume handling before part-ready: ${handling.failure}';
    }
    printProgress('Housing missing-part and local-retry checks passed backend $backend');
  }
}
