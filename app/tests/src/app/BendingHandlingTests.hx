package app;

import RobotKitRuntime;
import processkit.session.MissionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import robotkit.world.RobotWorld;
import std.fs.Files;
import std.fs.Path;

/** The public application surfaces run the physical stock-handling acceptance check. */
class BendingHandlingTests {
  public static function main():Void {
    var root = Files.workingDirectory().toString();
    while (!Files.metadata(root
      + "/manufacturing/machinekit/examples/press-brake/materia.handling.project.hxd").isOk()) {
      var parent = ({var _p = Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Could not locate Materia repository";
      root = parent;
    }
    Files.setWorkingDirectory(root).unwrap();
    run(root, (condition, message) -> {
      if (!condition) throw message;
    });
    println("Bending handling tests passed");
  }

  /** No access overrides: every observation comes from a public application or runtime surface. */
  public static function run(root:String, check:Bool->String->Void):Void {
    var manifest = root + "/manufacturing/machinekit/examples/press-brake/materia.handling.project.hxd";
    var generated = MateriaProjectRunner.loadProject(manifest);
    var project = new ProjectDocumentSession(null, false), simulation = new ApplicationSimulation(new RobotWorld());
    try {
      project.openGeneratedProject(generated, manifest);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      check(simulation.rebuild(project.sensors, project.scene, project),
        'Bending handling builds: ${simulation.error}');
      var mission = MissionSessionProvider.player(simulation),
        stock = SheetStockSessionProvider.stock(simulation, "project:blank");
      if (mission == null || stock == null) throw "Bending handling lost its mission or physical source stock";
      var active = simulation.activeSession();
      if (active == null) throw "Bending handling lost its shared native session";
      var rootObject = stock.sheet.root, start = active.objectPose(rootObject);
      check(simulation.environmentObject(stock.id) == rootObject, "The stock retains its authored physical root");
      if (project.robotTools.length != 1) throw "Bending handling needs one grouped suction tool";
      var record = project.robotTools[0], robot = mission.assemblyRobot();
      var frame = robot.toolFrames.get(record.contact.occurrence);
      if (frame == null) throw "Bending handling lost its mounted contact frame";
      var arm = new robotkit.manipulation.Manipulator(robot.model, robot.model.links[0].id, frame.id);
      var carrier = robot.part("project:" + record.contact.occurrence), indices = arm.jointIndices();
      var minimumMargin = 1.0, intendedContacts = 0, collisions = 0, verifiedPickup = false;
      var minimumJoint = "", minimumTime = 0.0, minimumPosition = 0.0, firstCollision = "";
      var pickupLift = 0.0;
      while (mission.completed < 4 && active.simulationTime() < 90.0) {
        simulation.step();
        if (mission.failure != null) throw 'Bending handling mission: ${mission.failure}';
        if (!verifiedPickup && mission.completed >= 1) {
          verifiedPickup = true;
          pickupLift = active.objectPose(rootObject).z - start.z;
          check(SimulatedToolsSessionProvider.heldIds(simulation).indexOf(stock.id) >= 0
            && active.objectCarrier(rootObject).rawValue != 0,
            "The grouped tool carries the authored sheet root after pickup");
          check(pickupLift > 0.075, "The sheet lifts from the source stock table");
        }
        var measured = robot.runtime.snapshot();
        if (measured.faultCode != 0 || measured.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
          throw 'Bending handling runtime fault ${measured.faultCode}, safety ${measured.safety}';
        for (index in 0...indices.length) {
          var limit = arm.group.limitsOf(index), position = measured.q.get(indices[index]);
          var margin = Math.min(position - limit.lower, limit.upper - position) / (limit.upper - limit.lower);
          if (margin < minimumMargin) {
            minimumMargin = margin;
            minimumJoint = arm.group.jointIds[index];
            minimumTime = active.simulationTime();
            minimumPosition = position;
          }
        }
        for (contact in robot.runtime.contacts()) {
          if (!contact.active || contact.distance >= -1e-5) continue;
          // The runtime also reports the carried sheet's contact loads at the wrist.
          // These are material/process observations, not contact by the robot geometry.
          if (contact.carriedObject != 0) {
            var carriedSheet = false;
            for (part in stock.sheet.physicalParts())
              if (part.object.handle.rawValue == contact.carriedObject) carriedSheet = true;
            if (!carriedSheet) throw "Bending handling arm carries an unexpected payload";
            continue;
          }
          var intended = false;
          if (contact.linkIndex == carrier.linkIndex
            && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object)
            for (wall in stock.sheet.wallBodies())
              if (wall.handle.rawValue == contact.otherObject) intended = true;
          if (intended) intendedContacts++;
          else {
            collisions++;
            if (firstCollision.length == 0) {
              var body = robot.model.links[contact.linkIndex].id;
              var other = contact.otherKind == robotkit.runtime.RobotContactOtherKind.RobotLink
                ? 'robot ${contact.otherRobot}, link ${contact.otherLink}' : 'object ${contact.otherObject}';
              if (contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object)
                for (visual in simulation.environmentVisualState()) {
                  var object = simulation.environmentObject(visual.id);
                  if (object != null && object.handle.rawValue == contact.otherObject) other = visual.id;
                }
              firstCollision = 'time ${active.simulationTime()}, $body / $other, depth ${contact.distance}';
            }
          }
        }
      }
      check(mission.completed == 4, "The oriented source mission completes pickup, transfer and placement");
      check(minimumMargin >= 0.1,
        'Bending handling joint margin $minimumMargin at $minimumJoint, $minimumPosition rad, $minimumTime s');
      check(collisions == 0, 'Bending handling unplanned contacts $collisions: $firstCollision');
      check(intendedContacts > 0, "Bending handling reaches actual tool-to-sheet contacts");
      check(SimulatedToolsSessionProvider.heldIds(simulation).indexOf(stock.id) < 0
        && active.objectCarrier(rootObject).rawValue == 0,
        "The grouped tool releases the same authored sheet root onto the outfeed");
      var model:Null<materia.project.SceneArtifactSuction> = record.suction;
      if (record.sensor == null || model == null) throw "Bending handling lost its pressure model";
      var pressure:Null<Float> = null, measured = robot.runtime.snapshot();
      for (index in 0...measured.sensors.length) {
        var reading = measured.sensors.get(index);
        if (reading.sensorId == record.sensor && reading.values.length == 1) pressure = reading.values.get(0);
      }
      if (pressure == null) throw 'Bending handling lost its vacuum frame "${record.sensor}"';
      check(pressure < model.graspThresholdKpa,
        "The physical vacuum sensor confirms release below the authored grasp threshold");
      for (_ in 0...100) simulation.step();
      var landed = stock.sheet.wallFrame(project.sheets[0].graph.walls[0].id);
      check(Math.abs(landed.translation().x - 0.950) < 0.0002
        && Math.abs(landed.translation().y + 0.500) < 0.0002
        && Math.abs(landed.translation().z - 0.800) < 0.0002,
        "Measured grasp placement seats the stock origin on the outfeed");
    } catch (failure:Exception) {
      simulation.dispose();
      project.dispose();
      throw failure;
    }
    simulation.dispose();
    project.dispose();
  }
}
