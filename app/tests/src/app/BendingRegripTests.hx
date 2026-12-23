package app;

import RobotKitRuntime;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import processkit.session.MissionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import robotkit.world.RobotWorld;
import spatialkit.Vec3;
import std.fs.Files;

/** A supported release and a shifted material grip must carry the same native stock root. */
class BendingRegripTests {
  public static function main():Void {
    var cwd = Files.workingDirectory().toString();
    run(cwd);
    run(cwd, {occurrence: "centringTable/top", connector: "seat"});
  }

  public static function run(root:String, ?support:SceneArtifactPlace):Void {
    var manifest = root + "/manufacturing/machinekit/examples/press-brake/materia.cell.project.toml";
    var generated = MateriaProjectRunner.loadProject(manifest),
      original = generated.missions == null ? null : generated.missions[0];
    if (original == null || original.steps.length != 5) throw "Regrip test needs the current generated cell mission";
    var bend = original.steps[2].bend, frame = original.steps[2].at;
    if (bend == null || frame == null) throw "Regrip test lost the stock grip and mounted material datum";
    var pickup = original.steps[0];
    var target = support == null ? {occurrence: "regripTable/top", connector: "seat"} : support;
    var regrip:SceneArtifactMissionStep = {
      kind: "regrip",
      tool: pickup.tool,
      at: target,
      toolRotation: pickup.toolRotation,
      approachAxis: [0, 0, 1],
      approachDistance: 0.1,
      timeoutSeconds: 90,
      regrip: {
        stock: bend.stock,
        toolFrame: frame,
        grip: {
          wall: bend.grip.wall,
          xMm: bend.grip.xMm + 3,
          yMm: bend.grip.yMm,
          faceA: bend.grip.faceA,
          rotation: bend.grip.rotation
        }
      }
    };
    generated.missions = [{controllerId: original.controllerId, steps: [pickup, regrip]}];
    var project = new ProjectDocumentSession(null, false), simulation = new ApplicationSimulation(new RobotWorld());
    try {
      project.openGeneratedProject(generated, manifest);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      if (!simulation.rebuild(project.sensors, project.scene, project)) throw 'Regrip cell builds: ${simulation.error}';
      var mission = MissionSessionProvider.player(simulation),
        stock = SheetStockSessionProvider.stock(simulation, "project:" + bend.stock),
        active = simulation.activeSession();
      if (mission == null || stock == null || active == null || project.robotTools.length != 1)
        throw "Regrip test lost its physical stock or mounted tool";
      var robot = mission.assemblyRobot(), tool = project.robotTools[0], rootObject = stock.sheet.root;
      var carrier = robot.part("project:" + tool.contact.occurrence);
      var mounted = robot.toolFrames.get(tool.contact.occurrence);
      if (mounted == null) throw "Regrip lost its mounted contact frame";
      var arm = new robotkit.manipulation.Manipulator(robot.model, robot.model.links[0].id, mounted.id);
      var indices = arm.jointIndices(), minimumMargin = 1.0;
      var firstOffset:Null<Vec3> = null, released = false, pressureDropped = false, collisions = 0;
      while (!mission.finished && active.simulationTime() < 180) {
        simulation.step();
        if (mission.failure != null) throw 'Physical regrip step ${mission.stepIndex}: ${mission.failure}';
        if (stock.sheet.root != rootObject) throw "Regrip replaced the authored physical root";
        var measured = robot.runtime.snapshot();
        if (measured.faultCode != 0 || measured.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
          throw "Physical regrip robot fault or safety stop";
        for (index in 0...indices.length) {
          var limit = arm.group.limitsOf(index), position = measured.q.get(indices[index]);
          minimumMargin = Math.min(minimumMargin,
            Math.min(position - limit.lower, limit.upper - position) / (limit.upper - limit.lower));
        }
        if (mission.completed >= 1) {
          var body = active.objectCarrier(rootObject);
          if (body.rawValue == 0) released = true;
          else if (firstOffset == null)
            firstOffset = active.bodyPose(body).inverse().compose(active.objectPose(rootObject)).translation();
          for (index in 0...measured.sensors.length) {
            var sensor = measured.sensors.get(index);
            if (sensor.sensorId == tool.sensor && sensor.values.length == 1 && sensor.values.get(0) < 1)
              pressureDropped = true;
          }
        }
        for (contact in robot.runtime.contacts()) {
          if (!contact.active || contact.distance >= -1e-5) continue;
          if (contact.carriedObject != 0) {
            var carriedSheet = false;
            for (part in stock.sheet.physicalParts())
              if (part.object.handle.rawValue == contact.carriedObject) carriedSheet = true;
            if (!carriedSheet) throw "Physical regrip arm carries an unexpected payload";
            continue;
          }
          var intended = false;
          if (contact.linkIndex == carrier.linkIndex
            && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object)
            for (wall in stock.sheet.wallBodies()) if (wall.handle.rawValue == contact.otherObject) intended = true;
          if (!intended) collisions++;
        }
      }
      var before = firstOffset, body = active.objectCarrier(rootObject);
      if (!mission.finished || mission.completed != 2 || before == null || body.rawValue == 0
        || !released || !pressureDropped || SimulatedToolsSessionProvider.heldIds(simulation).indexOf(stock.id) < 0)
        throw "Regrip did not confirm a real release and fresh hold of the same stock";
      var after = active.bodyPose(body).inverse().compose(active.objectPose(rootObject)).translation();
      var shift = after.sub(before).norm();
      if (Math.abs(shift - 0.003) > 0.0005)
        throw 'Regrip changed its measured carrier offset by $shift m, expected 3 mm';
      if (collisions != 0) throw 'Physical regrip had $collisions unintended robot contacts';
      if (minimumMargin < 0.1) throw 'Physical regrip joint margin $minimumMargin is below 10 percent';
      println('Physical regrip on ${target.occurrence} passed: ${active.simulationTime()} s, measured grip shift $shift m, joint margin=$minimumMargin, collisions=$collisions');
    } catch (failure:Exception) {
      simulation.dispose();
      project.dispose();
      throw failure;
    }
    simulation.dispose();
    project.dispose();
  }
}
