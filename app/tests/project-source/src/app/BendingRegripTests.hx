package app;

import RobotKitRuntime;
import app.Present;
import app.project.ProjectDocumentSession;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.process.pressbrake.SheetStockSessionProvider;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.spatial.Vec3;
import std.fs.Files;

/** A supported release and a shifted material grip must carry the same native stock root. */
class BendingRegripTests {
  public static function main():Void {
    app.desktop.BuiltinWorkbenches.install();
    final cwd = Files.workingDirectory().toString();
    run(cwd);
    run(cwd, {occurrence: "centringTable/top", connector: "seat"});
  }

  public static function run(_root:String, ?support:SceneArtifactPlace):Void {
    final generated = PressBrakeSceneFixture.loadCell();
    final original = generated.missions == null ? null : generated.missions[0];
    if (original == null || original.steps.length != 5) throw "Regrip test needs the current generated cell mission";
    final bend = SheetBendingArtifact.bend(original.steps[2]);
    final frame = original.steps[2].at;
    if (bend == null || frame == null) throw "Regrip test lost the stock grip and mounted material datum";
    final pickup = original.steps[0];
    final target = support ?? {occurrence: "regripTable/top", connector: "seat"};
    final regrip:SceneArtifactMissionStep = {
      kind: "regrip",
      tool: pickup.tool,
      at: target,
      toolRotation: pickup.toolRotation,
      approachAxis: [0, 0, 1],
      approachDistance: 0.1,
      timeoutSeconds: 90,
      extensions: [SheetBendingArtifact.regripExtension({
        stock: bend.stock,
        toolFrame: frame,
        grip: {
          wall: bend.grip.wall,
          xMm: bend.grip.xMm + 3,
          yMm: bend.grip.yMm,
          faceA: bend.grip.faceA,
          rotation: bend.grip.rotation
        }
      })]
    };
    generated.missions = [{controllerId: original.controllerId, steps: [pickup, regrip]}];
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer {
      simulation.dispose();
      project.dispose();
    }
    project.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!simulation.rebuild(SensorConfiguration.of(project), project.scene,
      Present.of(project.extensions.get(SimulationHostServices.PROJECT)))) {
      throw 'Regrip cell builds: ${simulation.error}';
    }
    final mission = MissionSessionProvider.player(simulation);
    final stock = SheetStockSessionProvider.stock(simulation, "project:" + bend.stock);
    final active = simulation.activeSession();
    if (mission == null || stock == null || active == null || project.robotTools.length != 1)
      throw "Regrip test lost its physical stock or mounted tool";
    final robot = mission.assemblyRobot();
    final tool = project.robotTools[0];
    final rootObject = stock.sheet.root;
    final carrier = robot.part("project:" + tool.contact.occurrence);
    final mounted = robot.toolFrames.get(tool.contact.occurrence);
    if (mounted == null) throw "Regrip lost its mounted contact frame";
    final arm = materia.robot.manipulation.Manipulator(robot.model, robot.model.links[0].id, mounted.id);
    final indices = arm.jointIndices();
    var minimumMargin = 1.0;
    var firstOffset:Null<Vec3> = null;
    var released = false;
    var pressureDropped = false;
    var collisions = 0;
    while (!mission.finished && active.simulationTime() < 180) {
      simulation.step();
      if (mission.failure != null) throw 'Physical regrip step ${mission.stepIndex}: ${mission.failure}';
      if (stock.sheet.root != rootObject) throw "Regrip replaced the authored physical root";
      final measured = robot.runtime.snapshot();
      if (measured.faultCode != 0 || measured.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
        throw "Physical regrip robot fault or safety stop";
      for (index in 0...indices.length) {
        final limit = arm.group.limitsOf(index);
        final position = measured.q.get(indices[index]);
        minimumMargin = Math.min(minimumMargin,
          Math.min(position - limit.lower, limit.upper - position) / (limit.upper - limit.lower));
      }
      if (mission.completed >= 1) {
        final body = active.objectCarrier(rootObject);
        if (body.rawValue == 0) released = true;
        else if (firstOffset == null)
          firstOffset = active.bodyPose(body).inverse().compose(active.objectPose(rootObject)).translation();
        for (index in 0...measured.sensors.length) {
          final sensor = measured.sensors.get(index);
          if (sensor.sensorId == tool.sensor && sensor.values.length == 1 && sensor.values.get(0) < 1)
            pressureDropped = true;
        }
      }
      for (contact in robot.runtime.contacts()) {
        if (!contact.active || contact.distance >= -1e-5) continue;
        if (contact.carriedObject != 0) {
          var carriedSheet = false;
          for (part in stock.sheet.physicalParts()) {
            if (part.object.handle.rawValue == contact.carriedObject) carriedSheet = true;
          }
          if (!carriedSheet) throw "Physical regrip arm carries an unexpected payload";
          continue;
        }
        var intended = false;
        if (contact.linkIndex == carrier.linkIndex
          && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object) {
          for (wall in stock.sheet.wallBodies()) {
            if (wall.handle.rawValue == contact.otherObject) intended = true;
          }
        }
        if (!intended) collisions++;
      }
    }
    final before = firstOffset;
    final body = active.objectCarrier(rootObject);
    if (!mission.finished || mission.completed != 2 || before == null || body.rawValue == 0
      || !released || !pressureDropped || !SimulatedToolsSessionProvider.heldIds(simulation).contains(stock.id)) {
      throw "Regrip did not confirm a real release and fresh hold of the same stock";
    }
    final after = active.bodyPose(body).inverse().compose(active.objectPose(rootObject)).translation();
    final shift = after.sub(before).norm();
    if (Math.abs(shift - 0.003) > 0.0005)
      throw 'Regrip changed its measured carrier offset by $shift m, expected 3 mm';
    if (collisions != 0) throw 'Physical regrip had $collisions unintended robot contacts';
    if (minimumMargin < 0.1) throw 'Physical regrip joint margin $minimumMargin is below 10 percent';
    println('Physical regrip on ${target.occurrence} passed: ${active.simulationTime()} s, measured grip shift $shift m, joint margin=$minimumMargin, collisions=$collisions');
  }
}
