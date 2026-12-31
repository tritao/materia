package app;

import materia.machine.process.pressbrake.MissionBending;
import BendingCellMotion;
import RobotKitRuntime;
import app.Present;
import app.project.ProjectDocumentSession;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.process.pressbrake.BendMissionSkill;
import materia.machine.process.pressbrake.PressBrakeSessionProvider;
import materia.machine.process.pressbrake.SheetStockSessionProvider;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.pressbrake.PressBrakeAlarm;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.fs.Files;
import std.fs.Path;

/** Public native integration from source pickup through actual finger registration, stroke and outfeed. */
class BendingCellTests {
  public static function main():Void {
    app.desktop.BuiltinWorkbenches.install();
    var root = Files.workingDirectory().toString();
    while (!Files.metadata(root + "/materia.workspace.toml").isOk()) {
      final parent = ({final _p = Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Could not locate Materia repository";
      root = parent;
    }
    Files.setWorkingDirectory(root).unwrap();
    run(root);
  }

  public static function run(root:String, ?job:String):Void {
    final generated = PressBrakeSceneFixture.loadCell(job);
    BendingPreparedStockTests.run(root, generated);
    runGenerated(root, generated);
  }

  /** Replay an immutable generated artifact while authoring the next reference part. */
  public static function runGenerated(_root:String, generated:MachineScene):Void {
    final plan = generated.missions == null ? null : generated.missions[0];
    if (plan == null) throw "Bending cell has no generated mission";
    final expectedSteps = plan.steps.length;
    var expectedBends = 0;
    var expectedClamps = 0;
    for (step in plan.steps) {
      if (step.kind == "bend") {
        expectedBends++;
        if (SheetBendingArtifact.bend(step)?.clampRegrip != null) expectedClamps++;
      }
    }
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    var observedTime = 0.0;
    var observedStep = -1;
    try {
      project.openGeneratedProject(generated, null);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      if (!simulation.rebuild(SensorConfiguration.of(project), project.scene,
        Present.of(project.extensions.get(SimulationHostServices.PROJECT)))) {
        throw 'Bending cell builds: ${simulation.error}';
      }
      final mission = MissionSessionProvider.player(simulation);
      final stock = SheetStockSessionProvider.stock(simulation, "project:blank");
      final active = simulation.activeSession();
      if (mission == null || stock == null || active == null || project.robotTools.length != 1)
        throw "Bending cell lost its robot, authored stock, session or mounted tool";
      final pressHost = PressBrakeSessionProvider.player(simulation);
      if (pressHost == null) throw "Bending cell lost its press controller";
      for (drive in pressHost.assemblyRobot().blueprint.cylinderDrives) {
        if (drive.control == materia.robot.runtime.CylinderControl.FlowLimited
          && Math.abs(drive.workingSpeed - BendingCellMotion.WORKING_SPEED_MM_PER_SECOND * 0.001) > 1e-9) {
          throw 'Bending cell working flow ${drive.workingSpeed} m/s disagrees with its authored setup';
        }
      }
      final robot = mission.assemblyRobot();
      final tool = project.robotTools[0];
      final carrier = robot.part("project:" + tool.contact.occurrence);
      final frame = robot.toolFrames.get(tool.contact.occurrence);
      if (frame == null) throw "Bending cell lost its mounted tool contact frame";
      final arm = materia.robot.manipulation.Manipulator(robot.model, robot.model.links[0].id, frame.id);
      final indices = arm.jointIndices();
      var minimumMargin = 1.0;
      var minimumJoint = "";
      var minimumTime = 0.0;
      final rootObject = stock.sheet.root;
      var collisions = 0;
      var payloadContactSamples = 0;
      var firstCollision = "";
      final releases:Map<Int, Float> = [];
      var maximumFollow = 0.0;
      var lastCompleted = 0;
      var nearestCup = Math.POSITIVE_INFINITY;
      var nextProgress = 10.0;
      final completedClamps:Map<Int, Bool> = [];
      while (!mission.finished && active.simulationTime() < 180 * expectedBends) {
        observedTime = active.simulationTime();
        observedStep = mission.stepIndex;
        if (observedTime >= nextProgress) {
          println('Bending mission step $observedStep: $observedTime simulated seconds');
          nextProgress += 10;
        }
        simulation.step();
        for (contact in robot.runtime.contacts()) {
          if (contact.linkIndex == carrier.linkIndex
            && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object) {
            for (wall in stock.sheet.wallBodies()) {
              if (wall.handle.rawValue == contact.otherObject)
                nearestCup = Math.min(nearestCup, contact.distance);
            }
          }
        }
        if (mission.failure != null) {
          final press = PressBrakeSessionProvider.player(simulation);
          final image = press?.outputs;
          var feedback = image == null ? "no press image"
            : 'phase=${image.phase}, ram=${image.ramPositionMm} mm, left=${image.fingerLeft}, right=${image.fingerRight}';
          if (press != null && press.failure != null) feedback += '; controller=${press.failure}';
          final stockPose = stock.occurrencePose();
          feedback += '; stockOrigin=[' + stockPose.position.join(",") + '], closestCupContact=' + nearestCup;
          feedback += '; toolLink=[' + simulation.physicalLinkPosition(carrier.robotIndex, carrier.linkIndex).join(",")
            + ']';
          final contacts = robot.runtime.contacts();
          for (contact in contacts) {
            if (contact.linkIndex == carrier.linkIndex) {
              feedback += '; cupContact=${contact.otherKind}:${contact.otherRobot}/${contact.otherLink}'
                + '/object=${contact.otherObject}/piece=${contact.toolPieceIndex}:${contact.otherPieceIndex}'
                + '/payload=${contact.carriedObject}/active=${contact.active}/distance=${contact.distance}';
            }
          }
          final rawBend = MissionBending.require(mission).lastBend;
          final bend:Null<BendMissionSkill> = rawBend == null ? null : cast(rawBend, BendMissionSkill);
          if (bend != null) {
            feedback +=
              '; registration=${bend.runner.registeredTravelMetres} m, contactRam=${bend.stroke.contactRamPositionMm} mm, nominalContactRam=${bend.stroke.nominalContactRamPositionMm()} mm';
            final entry = bend.runner.registrationEntry.translation();
            final command = bend.runner.commandedPose().translation();
            final contact = bend.stroke.contactGripPose().translation();
            feedback +=
              '; preparation=${bend.runner.preparationTravelMetres} m, entry=[${entry.x},${entry.y},${entry.z}], command=[${command.x},${command.y},${command.z}], materialContact=[${contact.x},${contact.y},${contact.z}]';
            final sample = bend.runner.observation;
            if (sample != null) {
              final target = sample.target.translation();
              final tcp = sample.measured.translation();
              final state = sample.snapshot;
              feedback +=
                '; followTarget=[${target.x},${target.y},${target.z}], measuredTcp=[${tcp.x},${tcp.y},${tcp.z}], angularError=${sample.angularDeviationRadians}, stream=${state.sessionState}, active=${state.trajectoryActive}, queued=${state.trajectoryQueueDepth}';
              feedback += '; q=[' + [for (index in indices) state.positions.get(index)].join(",") + '], dq=['
                + [for (index in indices) state.velocities.get(index)].join(",") + ']';
              feedback += '; commandedDq=[' + sample.commandedVelocity.join(",") + '], limited=['
                + sample.limited.join(",")
                + '], fallback=${sample.fallback}, qpStatus=${sample.qpStatus}, qpIterations=${sample.qpIterations}, qpFailures=${sample.qpFailures}, maximumQpIterations=${sample.maximumQpIterations}';
            }
            for (error in bend.stroke.registrationErrors()) {
              feedback +=
                '; wall=${error.wall}, delta=[${error.displacement.x},${error.displacement.y},${error.displacement.z}] m, angle=${error.angle} rad';
            }
          }
          throw 'Bending cell step ${mission.stepIndex}, time ${active.simulationTime()}: ${mission.failure}; $feedback';
        }
        if (stock.sheet.root != rootObject) throw "A bend or regrip replaced the source root";
        if (mission.completed != lastCompleted) {
          println('Bending mission step $lastCompleted ${plan.steps[lastCompleted].kind}: completed at ${active.simulationTime()} s');
          lastCompleted = mission.completed;
        }
        final rawBending = MissionBending.require(mission).lastBend;
        final bending:Null<BendMissionSkill> = rawBending == null ? null : cast(rawBending, BendMissionSkill);
        if (bending != null) {
          maximumFollow = Math.max(maximumFollow, bending.runner.maximumDeviationMetres);
          if (bending.runner.clampRegripCompleted) completedClamps.set(bending.stroke.bendId(), true);
          if (bending.stroke.released()) {
            final id = bending.stroke.bendId();
            final released = stock.sheet.measuredAngle(id);
            if (!releases.exists(id)) {
              println('Bending mission released bend $id: ${released * 180 / Math.PI} degrees at ${active.simulationTime()} s');
            }
            releases.set(id, released);
          }
        }
        final measured = robot.runtime.snapshot();
        final stoppingBend = bending;
        final registrationStop = stoppingBend != null && stoppingBend.runner.registrationStopping()
          && measured.safety == RobotKitRuntimeConstants.RK_SAFETY_STOPPING;
        if (measured.faultCode != 0
          || (measured.safety != RobotKitRuntimeConstants.RK_SAFETY_READY && !registrationStop)) {
          throw 'Bending cell robot fault ${measured.faultCode}, safety ${measured.safety}';
        }
        for (index in 0...indices.length) {
          final limit = arm.group.limitsOf(index);
          final position = measured.q.get(indices[index]);
          final margin = Math.min(position - limit.lower, limit.upper - position) / (limit.upper - limit.lower);
          if (margin < minimumMargin) {
            minimumMargin = margin;
            minimumJoint = arm.group.jointIds[index];
            minimumTime = active.simulationTime();
          }
        }
        final press = PressBrakeSessionProvider.player(simulation);
        if (press == null || press.failure != null) throw "Bending cell lost its healthy press controller";
        final image = press.outputs;
        if (image != null && image.alarm != PressBrakeAlarm.None) {
          final input = press.inputs;
          var observed = input == null ? "no input image"
            : 'top=${input.atTop}, decompressed=${input.decompressed}, gauge=${input.axesInPosition}, depth=${input.depthStopInPosition}, step=${input.programStep}/${input.configuredStep}, fingers=${input.fingerLeft}/${input.fingerRight}, holding=${input.holding}';
          final hosted = press.assemblyRobot();
          final positions = hosted.robot.snapshot().positions;
          final motion = materia.machine.sim.ui.MachineArtifactState.existing(project)?.machineMotion;
          final configured = motion?.pressBrake;
          if (configured != null) {
            for (sensor in hosted.blueprint.sensors) {
              if (configured.fingerSwitches.contains(sensor.id))
                observed += '; ${sensor.id}=${positions.get(sensor.joint)} rad';
            }
          }
          throw 'Bending cell press interlock ${image.alarm}, step ${mission.stepIndex}, time ${active.simulationTime()}, phase=${image.phase}, ram=${image.ramPositionMm} mm; $observed';
        }
        for (contact in robot.runtime.contacts()) {
          if (!contact.active || contact.distance >= -1e-5) continue;
          // The runtime also reports the carried sheet's contact loads at the wrist.
          // These are material/process observations, not contact by the robot geometry.
          if (contact.carriedObject != 0) {
            var carriedSheet = false;
            for (part in stock.sheet.physicalParts()) {
              if (part.object.handle.rawValue == contact.carriedObject) carriedSheet = true;
            }
            if (!carriedSheet) throw "Bending arm carries an unexpected payload";
            payloadContactSamples++;
            continue;
          }
          var intended = false;
          if (contact.linkIndex == carrier.linkIndex
            && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object) {
            for (wall in stock.sheet.wallBodies()) {
              if (wall.handle.rawValue == contact.otherObject) intended = true;
            }
          }
          if (!intended) {
            collisions++;
            if (firstCollision == "") {
              final other = contact.otherRobot == carrier.robotIndex ? robot : press.assemblyRobot();
              final knownRobot = other.parts.length > 0 && other.parts[0].robotIndex == contact.otherRobot;
              final otherName =
                (contact.otherKind == materia.robot.runtime.RobotContactOtherKind.RobotLink && knownRobot
                && contact.otherLink >= 0 && contact.otherLink < other.model.links.length)
                ? other.model.links[contact.otherLink].id : "unmapped";
              firstCollision =
                'time ${active.simulationTime()}, step ${mission.stepIndex}, link ${robot.model.links[contact.linkIndex].id}'
                + ', other $otherName (kind=${contact.otherKind}, robot=${contact.otherRobot}, link=${contact.otherLink}, object=${contact.otherObject})'
                + ', pieces ${contact.toolPieceIndex}/${contact.otherPieceIndex}, payload ${contact.carriedObject}, depth ${contact.distance}'
                + ', q=[' + [for (index in indices) measured.q.get(index)].join(",") + ']'
                + (image == null ? "" : ', press=${image.phase}, ram=${image.ramPositionMm}');
              println('Bending first unintended contact: $firstCollision');
            }
          }
        }
      }
      if (!mission.finished || mission.completed != expectedSteps)
        throw "Bending cell mission did not finish all generated physical steps";
      if ([for (_ in completedClamps.keys()) true].length != expectedClamps)
        throw "Not every clamped regrip confirmed release and a new seal";
      final cycleSeconds = active.simulationTime();
      if (plan.expectedDurationSeconds != null) {
        final expected = plan.expectedDurationSeconds;
        final error = Math.abs(cycleSeconds - expected) / cycleSeconds;
        println('Cell predicted $expected s, simulated $cycleSeconds s, time error ${100 * error}%');
        if (error > 0.15) throw "Bending cell time prediction differs from simulation by more than 15 percent";
      }
      final finalRaw = MissionBending.require(mission).lastBend;
      final bend:Null<BendMissionSkill> = finalRaw == null ? null : cast(finalRaw, BendMissionSkill);
      if (bend == null || bend.stroke.releasedAngle == null || !bend.stroke.released())
        throw "Bending cell did not physically release its bend";
      if (maximumFollow >= 0.001) throw "Bending cell follow exceeded 1 mm";
      if (collisions != 0) throw 'Bending cell has $collisions unintended robot contacts: $firstCollision';
      if (minimumMargin < 0.1)
        throw 'Bending cell joint margin $minimumMargin at $minimumJoint, $minimumTime s is below 10 percent';
      if (stock.sheet.root != rootObject || SimulatedToolsSessionProvider.heldIds(simulation).contains(stock.id)
        || active.objectCarrier(rootObject).rawValue != 0) {
        throw "Bending cell did not release the same source root onto the outfeed";
      }
      final record = SheetBendingArtifact.sheets(project.artifactExtensions)[0];
      if ([for (_ in releases.keys()) true].length != expectedBends) throw "Not every bend confirmed physical release";
      final id = record.graph.bends[0].id;
      final target = record.graph.bends[0].angle;
      for (_ in 0...100) simulation.step();
      if (expectedBends > 1) {
        final landing = plan.steps[plan.steps.length - 1].at;
        final definition = generated.assemblyDefinition;
        if (landing == null || definition == null)
          throw "Multi-bend outfeed needs its derived stock-origin support datum";
        final assembly = materia.cad.modeling.AssemblyState(definition, generated.assemblyState);
        final expectedPose = assembly.worldConnector(landing.occurrence, landing.connector);
        final actualPose = stock.occurrencePose();
        final dx = actualPose.position[0] - expectedPose.x * 0.001;
        final dy = actualPose.position[1] - expectedPose.y * 0.001;
        final dz = actualPose.position[2] - expectedPose.z * 0.001;
        final dot = Math.abs(actualPose.rotation[0] * expectedPose.qx + actualPose.rotation[1] * expectedPose.qy
          + actualPose.rotation[2] * expectedPose.qz + actualPose.rotation[3] * expectedPose.qw);
        final drift = Math.sqrt(dx * dx + dy * dy + dz * dz);
        final tilt = 2 * Math.acos(Math.min(1, dot));
        if (drift > 0.002 || tilt > Math.PI / 90)
          throw 'Released outfeed stock left its support pose: $drift m, $tilt rad';
      }
      final angle = stock.sheet.measuredAngle(id);
      println('Cell stroke result: cycle=$cycleSeconds s, follow=$maximumFollow m, collisions=$collisions, materialContactSamples=$payloadContactSamples, margin=$minimumMargin, deepest=${bend.stroke.deepestDepthMm} mm, loaded=${bend.stroke.loadedAngleBeforeRelease}, released=$angle rad');
      for (expected in record.graph.bends) {
        final measured = stock.sheet.measuredAngle(expected.id);
        println('Released bend ${expected.id}: ${measured * 180 / Math.PI} degrees, target ${expected.angle * 180 / Math.PI} degrees');
        if (Math.abs(measured - expected.angle) > Math.PI / 360)
          throw 'Released bend ${expected.id} angle $measured differs from ${expected.angle} by more than 0.5 degrees';
      }
      if (Math.abs(angle - target) > Math.PI / 360)
        throw 'Bending cell released angle $angle differs from $target by more than 0.5 degrees';
      println('Physical bending cell integration passed: $cycleSeconds s, angle=$angle, follow=$maximumFollow m, collisions=$collisions, joint margin=$minimumMargin');
    } catch (failure:Exception) {
      simulation.dispose();
      project.dispose();
      throw 'Bending cell at step $observedStep, time $observedTime s: $failure';
    }
    simulation.dispose();
    project.dispose();
  }
}
