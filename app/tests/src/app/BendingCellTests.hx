package app;

import RobotKitRuntime;
import robotkit.world.RobotWorld;
import sys.FileSystem;

/** Public native integration from source pickup through actual finger registration, stroke and outfeed. */
class BendingCellTests {
  public static function main():Void {
    var root = Sys.getCwd();
    while (!FileSystem.exists(root + "/machinekit/examples/press-brake/materia.cell.project.json")) {
      var parent = haxe.io.Path.directory(root);
      if (parent == root || parent.length == 0) throw "Could not locate Materia repository";
      root = parent;
    }
    Sys.setCwd(root);
    run(root);
  }
  public static function run(root:String):Void {
    var manifest = root + "/machinekit/examples/press-brake/materia.cell.project.json";
    var generated = MateriaProjectRunner.loadProject(manifest);
    BendingPreparedStockTests.run(root, generated);
    var project = new ProjectDocumentSession(null, false), simulation = new ApplicationSimulation(new RobotWorld());
    try {
      project.openGeneratedProject(generated, manifest);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      if (!simulation.rebuild(project.sensors, project.scene, project)) throw 'Bending cell builds: ${simulation.error}';
      var mission = simulation.missionPlayer(), stock = simulation.sheetStock("project:blank"), active = simulation.activeSession();
      if (mission == null || stock == null || active == null || project.robotTools.length != 1)
        throw "Bending cell lost its robot, authored stock, session or mounted tool";
      var pressHost = simulation.pressBrakePlayer();
      if (pressHost == null) throw "Bending cell lost its press controller";
      for (drive in pressHost.assemblyRobot().blueprint.cylinderDrives)
        if (drive.control == robotkit.runtime.CylinderControl.FlowLimited
          && Math.abs(drive.workingSpeed - BendingCellMotion.WORKING_SPEED_MM_PER_SECOND * 0.001) > 1e-9)
          throw 'Bending cell working flow ${drive.workingSpeed} m/s disagrees with its authored setup';
      var robot = mission.assemblyRobot(), tool = project.robotTools[0];
      var carrier = robot.part("project:" + tool.contact.occurrence);
      var frame = robot.toolFrames.get(tool.contact.occurrence);
      if (frame == null) throw "Bending cell lost its mounted tool contact frame";
      var arm = new robotkit.manipulation.Manipulator(robot.model, robot.model.links[0].id, frame.id);
      var indices = arm.jointIndices(), minimumMargin = 1.0, minimumJoint = "", minimumTime = 0.0;
      var rootObject = stock.sheet.root, collisions = 0, firstCollision = "";
      while (!mission.finished && active.simulationTime() < 180) {
        simulation.step();
        if (mission.failure != null) {
          var press = simulation.pressBrakePlayer();
          var image = press == null ? null : press.outputs;
          var feedback = image == null ? "no press image" : 'phase=${image.phase}, ram=${image.ramPositionMm} mm, left=${image.fingerLeft}, right=${image.fingerRight}';
          if (press != null && press.failure != null) feedback += '; controller=${press.failure}';
          var contacts = robot.runtime.contacts();
          for (contact in contacts) if (contact.linkIndex == carrier.linkIndex)
            feedback += '; cupContact=${contact.otherKind}:${contact.otherRobot}/${contact.otherLink}'
              + '/object=${contact.otherObject}/piece=${contact.toolPieceIndex}:${contact.otherPieceIndex}'
              + '/payload=${contact.carriedObject}/active=${contact.active}/distance=${contact.distance}';
          var bend = mission.lastBend;
          if (bend != null) feedback += '; registration=${bend.runner.registeredTravelMetres} m, contactRam=${bend.stroke.contactRamPositionMm} mm, nominalContactRam=${bend.stroke.nominalContactRamPositionMm()} mm';
          if (bend != null) {
            var entry = bend.runner.registrationEntry.translation, command = bend.runner.commandedPose().translation;
            var contact = bend.stroke.contactGripPose().translation;
            feedback += '; preparation=${bend.runner.preparationTravelMetres} m, entry=[${entry.x},${entry.y},${entry.z}], command=[${command.x},${command.y},${command.z}], materialContact=[${contact.x},${contact.y},${contact.z}]';
            var sample = bend.runner.observation;
            if (sample != null) {
              var target = sample.target.translation, tcp = sample.measured.translation, state = sample.snapshot;
              feedback += '; followTarget=[${target.x},${target.y},${target.z}], measuredTcp=[${tcp.x},${tcp.y},${tcp.z}], angularError=${sample.angularDeviationRadians}, stream=${state.sessionState}, active=${state.trajectoryActive}, queued=${state.trajectoryQueueDepth}';
              feedback += '; q=[' + [for (index in indices) state.positions.get(index)].join(",")
                + '], dq=[' + [for (index in indices) state.velocities.get(index)].join(",") + ']';
              feedback += '; commandedDq=[' + sample.commandedVelocity.join(",") + '], limited=['
                + sample.limited.join(",") + '], fallback=${sample.fallback}, qpStatus=${sample.qpStatus}, qpIterations=${sample.qpIterations}, qpFailures=${sample.qpFailures}, maximumQpIterations=${sample.maximumQpIterations}';

            }
          }
          if (bend != null) for (error in bend.stroke.registrationErrors())
            feedback += '; wall=${error.wall}, delta=[${error.displacement.x},${error.displacement.y},${error.displacement.z}] m, angle=${error.angle} rad';
          throw 'Bending cell step ${mission.stepIndex}, time ${active.simulationTime()}: ${mission.failure}; $feedback';
        }
        var measured = robot.runtime.snapshot();
        var stoppingBend = mission.lastBend;
        var registrationStop = stoppingBend != null && stoppingBend.runner.registrationStopping()
          && measured.safety == RobotKitRuntimeConstants.RK_SAFETY_STOPPING;
        if (measured.faultCode != 0 || measured.safety != RobotKitRuntimeConstants.RK_SAFETY_READY && !registrationStop)
          throw 'Bending cell robot fault ${measured.faultCode}, safety ${measured.safety}';
        for (index in 0...indices.length) {
          var limit = arm.group.limitsOf(index), position = measured.q.get(indices[index]);
          var margin = Math.min(position - limit.lower, limit.upper - position) / (limit.upper - limit.lower);
          if (margin < minimumMargin) {
            minimumMargin = margin; minimumJoint = arm.group.jointIds[index]; minimumTime = active.simulationTime();
          }
        }
        var press = simulation.pressBrakePlayer();
        if (press == null || press.failure != null) throw "Bending cell lost its healthy press controller";
        var image = press.outputs;
        if (image != null && image.alarm != processkit.pressbrake.PressBrakeAlarm.None) {
          var input = press.inputs;
          var observed = input == null ? "no input image" : 'top=${input.atTop}, decompressed=${input.decompressed}, gauge=${input.axesInPosition}, depth=${input.depthStopInPosition}, step=${input.programStep}/${input.configuredStep}, fingers=${input.fingerLeft}/${input.fingerRight}, holding=${input.holding}';
          var hosted = press.assemblyRobot(), positions = hosted.robot.snapshot().positions;
          var motion = project.machineMotion, configured = motion == null ? null : motion.pressBrake;
          if (configured != null) for (sensor in hosted.blueprint.sensors)
            if (configured.fingerSwitches.indexOf(sensor.id) >= 0)
              observed += '; ${sensor.id}=${positions.get(sensor.joint)} rad';
          throw 'Bending cell press interlock ${image.alarm}, step ${mission.stepIndex}, time ${active.simulationTime()}, phase=${image.phase}, ram=${image.ramPositionMm} mm; $observed';
        }
        for (contact in robot.runtime.contacts()) {
          if (!contact.active || contact.distance >= -1e-5) continue;
          var intended = false;
          if (contact.linkIndex == carrier.linkIndex && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object)
            for (wall in stock.sheet.wallBodies()) if (wall.handle.rawValue() == contact.otherObject) intended = true;
          if (!intended) {
            collisions++;
            if (firstCollision.length == 0) {
              var other = contact.otherRobot == carrier.robotIndex ? robot : press.assemblyRobot();
              var knownRobot = other.parts.length > 0 && other.parts[0].robotIndex == contact.otherRobot;
              var otherName = contact.otherKind == robotkit.runtime.RobotContactOtherKind.RobotLink && knownRobot
                && contact.otherLink >= 0 && contact.otherLink < other.model.links.length
                ? other.model.links[contact.otherLink].id : "unmapped";
              firstCollision = 'time ${active.simulationTime()}, step ${mission.stepIndex}, link ${robot.model.links[contact.linkIndex].id}'
                + ', other $otherName (kind=${contact.otherKind}, robot=${contact.otherRobot}, link=${contact.otherLink}, object=${contact.otherObject})'
                + ', pieces ${contact.toolPieceIndex}/${contact.otherPieceIndex}, payload ${contact.carriedObject}, depth ${contact.distance}'
                + ', q=[' + [for (index in indices) measured.q.get(index)].join(",") + ']'
                + (image == null ? "" : ', press=${image.phase}, ram=${image.ramPositionMm}');
              Sys.println('Bending first unintended contact: $firstCollision'); Sys.stdout().flush();
            }
          }
        }
      }
      if (!mission.finished || mission.completed != 5) throw "Bending cell mission did not finish its five physical steps";
      var cycleSeconds = active.simulationTime();
      var bend = mission.lastBend;
      if (bend == null || bend.stroke.releasedAngle == null || !bend.stroke.released()) throw "Bending cell did not physically release its bend";
      if (bend.runner.maximumDeviationMetres >= 0.001) throw "Bending cell follow exceeded 1 mm";
      if (collisions != 0) throw 'Bending cell has $collisions unintended robot contacts: $firstCollision';
      if (minimumMargin < 0.1) throw 'Bending cell joint margin $minimumMargin at $minimumJoint, $minimumTime s is below 10 percent';
      if (stock.sheet.root != rootObject || simulation.heldObjectIds().indexOf(stock.id) >= 0
        || active.objectCarrier(rootObject).rawValue() != 0) throw "Bending cell did not release the same source root onto the outfeed";
      var record = project.sheets[0], id = record.graph.bends[0].id, target = record.graph.bends[0].angle;
      for (_ in 0...100) simulation.step();
      var angle = stock.sheet.measuredAngle(id);
      Sys.println('Cell stroke result: cycle=$cycleSeconds s, follow=${bend.runner.maximumDeviationMetres} m, collisions=$collisions, margin=$minimumMargin, deepest=${bend.stroke.deepestDepthMm} mm, loaded=${bend.stroke.loadedAngleBeforeRelease}, released=$angle rad');
      if (Math.abs(angle - target) > Math.PI / 360) throw 'Bending cell released angle $angle differs from $target by more than 0.5 degrees';
      Sys.println('Physical bending cell integration passed: $cycleSeconds s, angle=$angle, follow=${bend.runner.maximumDeviationMetres} m, collisions=$collisions, joint margin=$minimumMargin');
    } catch (failure:Dynamic) { simulation.dispose(); project.dispose(); throw failure; }
    simulation.dispose(); project.dispose();
  }
}
