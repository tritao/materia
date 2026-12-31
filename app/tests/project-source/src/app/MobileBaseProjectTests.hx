package app;

import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkLimitsFromDrives;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyDefinition;
import materia.cad.modeling.AssemblyState;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.MissionOverlayView;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.SceneArtifact;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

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
class MobileBaseProjectTests {
  public static function checkMobileBase(_root:String):Void {
    final generated = MobileBaseSceneFixture.loadCell();
    final limitSession = ProjectDocumentSession(false);
    limitSession.openGeneratedProject(generated, null);
    final wheelSection = limitSession.mobileBase;
    if (wheelSection == null) throw "the mobile base project should declare its drive";
    final wheels = checkLimitsFromDrives(limitSession,
      [wheelSection.leftWheel, wheelSection.rightWheel],
      "the mobile base");
    final wheelLimits = wheels.get(wheelSection.leftWheel);
    // A NEMA 23 on 24 V turns 137 rad/s with half its holding torque (0.63 N m); the 10:1 gearhead at 90% makes that 13.7 rad/s and 5.7 N m.
    check(wheelLimits != null && Math.abs(wheelLimits[0] - 13.71) < 0.02 && Math.abs(wheelLimits[1] - 5.67) < 0.01,
      'the wheels run to ${wheelLimits == null ? 0 : wheelLimits[0]} rad/s and ${wheelLimits == null ? 0 : wheelLimits[1]} N m');
    limitSession.dispose();
    final drive = generated.mobileBase;
    if (drive == null) throw "the mobile base project should declare its drive";
    final section:materia.project.SceneArtifact.SceneArtifactMobileBase = drive;
    final wheelRadius:Float = section.wheelRadius;
    // Driven by hand here: without its mission the robot waits for commands.
    check(generated.missions != null, "the mobile base cell ships a mission");
    generated.missions = null;
    function pose(simulation:ApplicationSimulation, id:String):{position:Array<Float>, rotation:Array<Float>} {
      for (entry in simulation.capturePresentationSnapshot().environment) {
        if (entry.id == id) {
          return {
            position: entry.position,
            rotation: entry.rotation
          };
        }
      }
      throw 'mobile base has no simulated pose for $id';
    }
    function yaw(rotation:Array<Float>):Float return Math.atan2(2
      * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final label = backend == ApplicationSimulation.MUJOCO ? "MuJoCo" : "deterministic";
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      check(session.mobileBase != null, "opening the mobile base project installs its drive");
      final world = RobotWorld();
      final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'mobile base builds on the $label backend: ${simulation.error}');
      final base = simulation.mobileBase();
      if (base == null) throw 'mobile base has no drive on the $label backend';
      final id = "assembly:" + Present.of(generated.assemblyDefinition).id;
      final odometry:materia.robot.autonomy.mobile.DifferentialOdometry = Present.of(base.driveModel.createOdometry());
      function step(seconds:Float):Void {
        final until = Present.of(simulation.activeSession()).simulationTime() + seconds - 1e-9;
        while (Present.of(simulation.activeSession()).simulationTime() < until) {
          simulation.step();
          final observed = world.snapshot().robot(id);
          if (observed == null) throw "mobile base is missing from the world snapshot";
          odometry.update(observed);
        }
      }
      step(0.1);
      final startPlate = pose(simulation,
        "project:robot/basePlate");
      final startLidar = pose(simulation, "project:robot/lidar");
      // One second straight ahead at 0.4 m/s.
      base.command(materia.robot.mobile.Twist2(0.4, 0.0));
      var t0 = Present.of(simulation.activeSession()).simulationTime();
      step(1.0);
      final travelled = Present.of(simulation.activeSession()).simulationTime() - t0;
      final plate = pose(simulation, "project:robot/basePlate");
      final lidar = pose(simulation, "project:robot/lidar");
      final dx = plate.position[0] - startPlate.position[0];
      check(Math.abs(dx - 0.4 * travelled) < 0.02 && Math.abs(plate.position[1] - startPlate.position[1]) < 1e-3
        && Math.abs(plate.position[2] - startPlate.position[2]) < 1e-3,
        '$label: the chassis rolls 0.4 m/s straight ahead, moved ${dx} m in ${travelled} s');
      check(Math.abs(lidar.position[0] - startLidar.position[0] - dx) < 1e-3
        && Math.abs(lidar.position[2] - startLidar.position[2]) < 1e-3,
        '$label: the lidar rides the chassis');
      final observed = world.snapshot().robot(id);
      if (observed == null) throw "mobile base is missing from the world snapshot";
      final wheelRate = 0.4 / wheelRadius;
      final leftRate = observed.velocities.get(odometry.leftWheelJoint);
      final rightRate = observed.velocities.get(odometry.rightWheelJoint);
      check(odometry.leftDirection == 1 && odometry.rightDirection == -1,
        '$label: the authored wheel shafts point outward');
      check(Math.abs(leftRate - wheelRate) < 0.05 * wheelRate && Math.abs(rightRate + wheelRate) < 0.05 * wheelRate,
        '$label: the wheels spin at v / r, the right one negative (${leftRate}, ${rightRate}; '
        + 'CAD joint indices ${odometry.leftWheelJoint}, ${odometry.rightWheelJoint})');
      // Half a second turning in place at 1 rad/s.
      final startYaw = yaw(plate.rotation);
      base.command(materia.robot.mobile.Twist2(0.0, 1.0));
      t0 = Present.of(simulation.activeSession()).simulationTime();
      step(0.5);
      final turned = Present.of(simulation.activeSession()).simulationTime() - t0;
      final spun = pose(simulation, "project:robot/basePlate");
      check(Math.abs(yaw(spun.rotation) - startYaw - turned) < 0.05
        && Math.abs(spun.position[0] - plate.position[0]) < 1e-3,
        '$label: the chassis turns in place counter-clockwise, ${yaw(spun.rotation) - startYaw} rad in ${turned} s');
      base.stop();
      step(0.1);
      final estimate = odometry.current();
      check(Math.abs(estimate.x - dx) < 0.02 && Math.abs(estimate.yaw - (yaw(spun.rotation) - startYaw)) < 0.05,
        '$label: wheel odometry follows the chassis (${estimate.x} m, ${estimate.yaw} rad)');
      println('mobile base ($label): ${Math.round(dx * 1000)} mm in ${travelled.roundTo(2)} s, '
        + 'turned ${(yaw(spun.rotation) - startYaw).roundTo(3)} rad, odometry ${Math.round(estimate.x * 1000)} mm');
      simulation.clear();
    }
  }

  /**
   * The mobile manipulator runs its round on its own: it stands where each goTo says, picks the
   * workpiece up, sets it down centred on the other table's seat and carries it back, and its chassis
   * never touches the room's walls, tables, pillar or dock. MuJoCo only, like the arm example's own
   * check: the test backend's contacts between robot links and free objects reach too far for parts
   * handled this closely, and push the workpiece off its table as the arm passes.
   */
  public static function checkMobileMission(_root:String):Void {
    final generated = MobileBaseSceneFixture.loadCell();
    final section:materia.project.SceneArtifact.SceneArtifactMobileBase = Present.of(generated.mobileBase);
    final work:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    final steps = work.steps;
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final placement = AssemblyState(definition, generated.assemblyState);
    var halfLength:Float = Present.of(section.footprintLength);
    var halfWidth:Float = Present.of(section.footprintWidth);
    halfLength /= 2;
    halfWidth /= 2;
    function yaw(rotation:Array<Float>):Float return Math.atan2(2
      * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    /** Separating-axis test of two rectangles on the floor: centre, half extents and heading. */
    function overlap(ax:Float,
        ay:Float,
        ahx:Float,
        ahy:Float,
        ayaw:Float,
        bx:Float,
        by:Float,
        bhx:Float,
        bhy:Float,
        byaw:Float):Bool {
      for (angle in [ayaw, ayaw + Math.PI / 2, byaw, byaw + Math.PI / 2]) {
        final ux = Math.cos(angle);
        final uy = Math.sin(angle);
        function reach(hx:Float, hy:Float, heading:Float):Float return hx * Math.abs(Math.cos(heading)
          * ux + Math.sin(heading) * uy) + hy * Math.abs(-Math.sin(heading) * ux + Math.cos(heading) * uy);
        final gap = Math.abs((bx - ax) * ux + (by - ay) * uy);
        if (gap > reach(ahx, ahy, ayaw) + reach(bhx, bhy, byaw)) return false;
      }
      return true;
    }
    for (backend in [ApplicationSimulation.MUJOCO]) {
      final label = backend == ApplicationSimulation.MUJOCO ? "MuJoCo" : "deterministic";
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'mobile base cell builds on the $label backend: ${simulation.error}');
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw 'mobile base cell has no mission on the $label backend';
      check(mission.obstacles.length == 8, '$label: the map has the four walls, two tables, pillar and dock');
      final log:Array<String> = [];
      var lastDone = 0;
      final trail:Array<String> = [];
      while (mission.completed < steps.length && Present.of(simulation.activeSession()).simulationTime() < 300) {
        simulation.step();
        final failure = mission.failure;
        if (failure
          != null) {
          throw '$label: the mission failed after ${mission.completed} steps: $failure\n${trail.join("\n")}';
        }
        final poses = simulation.capturePresentationSnapshot().environment;
        final plate = [for (entry in poses) if (entry.id == "project:robot/basePlate") entry][0];
        final heading = yaw(plate.rotation);
        trail.push('${Present.of(simulation.activeSession()).simulationTime().roundTo(2)} s: '
          + '${Math.round(plate.position[0] * 1000)}, ${Math.round(plate.position[1] * 1000)} mm, '
          + '${heading.roundTo(3)} rad, step ${mission.stepIndex}');
        if (trail.length > 150) trail.shift();
        for (box in mission.obstacles) {
          if (overlap(plate.position[0],
            plate.position[1],
            halfLength,
            halfWidth,
            heading,
            box.x,
            box.y,
            box.halfX,
            box.halfY,
            box.yaw)) {
            throw '$label: the chassis hits ${box.id} at ${plate.position[0]}, ${plate.position[1]}\n'
              + [for (index in 0...trail.length) if (index % 5 == 0) trail[index]].join("\n");
          }
        }
        if (mission.completed == lastDone) continue;
        final step = steps[lastDone];
        final now = Present.of(simulation.activeSession()).simulationTime().roundTo(1);
        switch step.kind {
          case "goTo":
            final goal:materia.project.SceneArtifact.SceneArtifactFloorPose = Present.of(step.pose);
            final error = Math.sqrt(Math.pow(plate.position[0] - goal.x, 2) + Math.pow(plate.position[1] - goal.y, 2));
            final turn = Math.abs(Math.atan2(Math.sin(heading - goal.yaw), Math.cos(heading - goal.yaw)));
            check(error < 0.08 && turn < 0.08, '$label: step $lastDone (goTo) ends ${error} m and ${turn} rad off');
          case "pick":
            check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).join(",")
              == "project:workpiece",
              '$label: step $lastDone picks the workpiece up');
          case "place":
            check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
              '$label: step $lastDone lets the workpiece go');
            // Let it settle, then it should rest centred on the seat.
            for (_ in 0...50) simulation.step();
            final at:materia.project.SceneArtifact.SceneArtifactPlace = Present.of(step.at);
            final seat = placement.worldConnector(at.occurrence, at.connector);
            final metres = generated.metresPerUnit;
            final piece = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id
              == "project:workpiece") entry][0];
            final off = Math.sqrt(Math.pow(piece.position[0] - seat.x * metres,
              2) + Math.pow(piece.position[1] - seat.y * metres,
              2));
            check(off < 0.02,
              '$label: step $lastDone sets the workpiece ${off} m from the centre of ${at.occurrence}\'s seat');
            check(piece.position[2] > seat.z * metres && piece.position[2] < seat.z * metres + 0.05,
              '$label: step $lastDone leaves the workpiece standing on ${at.occurrence} (centre at ${piece.position[2]} m)');
          default:
        }
        log.push('${step.kind} ${now}');
        lastDone = mission.completed;
      }
      check(mission.completed >= steps.length,
        '$label: the robot runs its whole round in five minutes, finished ${mission.completed} of ${steps.length} steps');
      println('mobile mission ($label): ${log.join(", ")} s');
      simulation.clear();
    }
  }

  /**
   * The base sees what the room's map lacks. A box dropped on the route ahead of the moving base, as if it
   * had fallen off a shelf, is read off the lidar: the base slows, stops short of it without touching it,
   * replans round it, and still completes its round (so the lidar never mistakes the room for obstacles
   * either). MuJoCo, like the mission check.
   */
  public static function checkMobileObstacle(_root:String):Void {
    final generated = MobileBaseSceneFixture.loadCell();
    final section:materia.project.SceneArtifact.SceneArtifactMobileBase = Present.of(generated.mobileBase);
    final work:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    var halfLength:Float = Present.of(section.footprintLength);
    var halfWidth:Float = Present.of(section.footprintWidth);
    halfLength /= 2;
    halfWidth /= 2;
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final sensors = materia.machine.sim.ui.MachineArtifactState.existing(session)?.robotSensors ?? [];
    check(sensors.length == 1 && sensors[0].kind == "lidar",
      "the mobile base cell mounts one lidar on the robot");
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      'mobile base cell builds: ${simulation.error}');
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    if (mission == null) throw "mobile base cell has no mission";
    check(mission.guard != null, "a mission with a lidar guards the base's motion");
    final active = simulation.activeSession();
    if (active == null) throw "mobile base cell has no session";
    final dt = simulation.timestep;
    function yaw(rotation:Array<Float>):Float return Math.atan2(2
      * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    /** The chassis' pose on the floor: x, y, heading. */
    function chassis():Array<Float> {
      final plate = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id
        == "project:robot/basePlate") entry][0];
      return [plate.position[0], plate.position[1], yaw(plate.rotation)];
    }
    /** Gap between two rectangles on the floor (centre, half extents, heading), negative when they overlap. */
    function gap(a:Array<Float>, ahx:Float, ahy:Float, b:Array<Float>, bhx:Float, bhy:Float):Float {
      var worst = Math.NEGATIVE_INFINITY;
      for (angle in [a[2], a[2] + Math.PI / 2, b[2], b[2] + Math.PI / 2]) {
        final ux = Math.cos(angle);
        final uy = Math.sin(angle);
        function reach(hx:Float, hy:Float, heading:Float):Float return hx * Math.abs(Math.cos(heading)
          * ux + Math.sin(heading) * uy) + hy * Math.abs(-Math.sin(heading) * ux + Math.cos(heading) * uy);
        final separation = Math.abs((b[0] - a[0]) * ux + (b[1] - a[1]) * uy) - reach(ahx, ahy, a[2]) - reach(bhx,
          bhy,
          b[2]);
        if (separation > worst) worst = separation;
      }
      return worst;
    }
    final trail:Array<String> = [];
    function step():Void {
      simulation.step();
      final failure = Present.of(mission).failure;
      if (failure != null)
        throw 'the mission failed after ${Present.of(mission).completed} steps: $failure\n${trail.join("\n")}';
    }
    // Cruise down the first leg.
    step();
    var before = chassis();
    var speed = 0.0;
    while (speed < 0.4 && active.simulationTime() < 20) {
      step();
      final now = chassis();
      speed = Math.sqrt(Math.pow(now[0] - before[0], 2) + Math.pow(now[1] - before[1], 2)) / dt;
      before = now;
    }
    check(speed >= 0.4 && mission.stepIndex == 0, 'the base cruises down its first leg (${speed} m/s)');
    final cruise = speed;
    // The route ahead of the base: drop the box on it, close enough that braking is called for.
    final overlay = mission.overlay();
    if (overlay == null) throw "a driving mission draws its overlay";
    final route = overlay.route;
    var nearest = 0;
    for (index in 0...route.length) {
      final near = Math.pow(route[nearest].x - before[0], 2) + Math.pow(route[nearest].y - before[1], 2);
      if (Math.pow(route[index].x - before[0], 2) + Math.pow(route[index].y - before[1], 2) < near) nearest = index;
    }
    var travelled = 0.0;
    var spot = route[nearest];
    for (index in nearest + 1...route.length) {
      travelled += Math.sqrt(Math.pow(route[index].x - route[index - 1].x,
        2) + Math.pow(route[index].y - route[index - 1].y,
        2));
      spot = route[index];
      if (travelled >= DROP_AHEAD) break;
    }
    // The box falls onto the cell's floor slab.
    final half = [0.2, 0.2, 0.25];
    active.stop();
    final box = active.createObject(materia.sim.MotionType.Dynamic,
      materia.sim.SimShape.box(half[0], half[1], half[2]),
      materia.spatial.Transform3(spot.x, spot.y, half[2] + 0.05, 0, 0, 0, 1),
      2.0);
    final dropped = active.simulationTime();
    function boxFloorPose():Array<Float> {
      final frame = Present.of(active).capture();
      final pose = frame.objectPose(box);
      frame.dispose();
      return [pose.x, pose.y, yaw([pose.qx, pose.qy, pose.qz, pose.qw])];
    }
    var landed:Null<Array<Float>> = null;
    var slowest = cruise;
    var stopped = false;
    var approached = false;
    var replans = 0;
    var closest = Math.POSITIVE_INFINITY;
    var seen = 0;
    var position = chassis();
    final steps = work.steps.length;
    while (mission.completed < steps && active.simulationTime() < 300) {
      step();
      final now = chassis();
      speed = Math.sqrt(Math.pow(now[0] - position[0], 2) + Math.pow(now[1] - position[1], 2)) / dt;
      position = now;
      final guard = mission.guard;
      if (guard != null) {
        if (guard.state is Approaching(_, _, _)) {
          approached = true;
        }
      }
      if (mission.stepIndex == 0) replans = Math.max(replans, mission.replans()).toInt();
      final pose = boxFloorPose();
      if (active.simulationTime() > dropped + 0.5) {
        if (landed == null) landed = pose;
        final clear = gap(now, halfLength, halfWidth, pose, half[0], half[1]);
        closest = Math.min(closest, clear);
        if (clear <= 0.0) throw 'the chassis touches the dropped box at ${now[0]}, ${now[1]}\n${trail.join("\n")}';
        if (mission.stepIndex == 0 && clear < 1.5) {
          slowest = Math.min(slowest, speed);
          if (speed < 0.02) {
            stopped = true;
            final view = mission.overlay();
            if (view != null) seen = Math.max(seen, view.obstacles.length).toInt();
          }
        }
      }
      trail.push('${active.simulationTime().roundTo(2)} s: ${Math.round(now[0] * 1000)}, ${Math.round(now[1] * 1000)} mm, '
        + '${speed.roundTo(2)} m/s, step ${mission.stepIndex}, replans ${mission.replans()}, ${mission.guard?.state}, ${mission.sensed.obstacles().length} sensed');
      if (trail.length > 400) trail.shift();
    }
    check(mission.completed >= steps,
      'the robot still runs its whole round in five minutes, finished ${mission.completed} of ${steps} steps (${mission.navigating()})\n'
      + [for (index in 0...trail.length) if (index % 8 == 0) trail[index]].join("\n"));
    check(approached && slowest < cruise * 0.5, 'the base slows for the box (${cruise} m/s down to ${slowest} m/s)');
    check(stopped, 'the base stops short of the box (slowest ${slowest} m/s)');
    check(replans > 0, 'the base replans round the box (${replans} replans)');
    check(seen > 0, "the overlay shows the obstacle the lidar added to the costmap");
    final ghost = mission.overlay();
    if (ghost == null
      || ghost.odometry == null || ghost.outline.length < 3) {
      throw "the overlay carries the odometry ghost";
    }
    // Odometry from the wheel joints follows the base's drive to within a few centimetres over the round.
    final believed:materia.spatial.Pose2 = ghost.odometry;
    final truth = chassis();
    check(Math.sqrt(Math.pow(believed.x - truth[0], 2) + Math.pow(believed.y - truth[1], 2)) < 0.05,
      'the odometry ghost follows the base (${Math.round(Math.sqrt(Math.pow(believed.x - truth[0], 2) + Math.pow(believed.y - truth[1], 2)) * 1000)} mm off)');
    final rest = boxFloorPose();
    final settled:Array<Float> = Present.of(landed);
    check(Math.abs(rest[0] - settled[0]) < 0.03 && Math.abs(rest[1] - settled[1]) < 0.03,
      'the base never pushes the box (${Math.round(Math.sqrt(Math.pow(rest[0] - settled[0], 2) + Math.pow(rest[1] - settled[1], 2)) * 1000)} mm)');
    println('mobile obstacle: cruise ${cruise.roundTo(2)} m/s, slowest ${slowest.roundTo(3)} m/s, '
      + 'closest ${Math.round(closest * 1000)} mm, ${replans} replans, round done at ${Math.round(active.simulationTime())} s');
    simulation.clear();
  }

  /** The overlay outlines the costmap's blocked area as runs: a 2 x 2 block, a cell of margin all round, is four sides of 2 m. */
  public static function checkMissionOverlayEdge():Void {
    final grid = materia.robot.navigation.OccupancyGrid2(0.5,
      materia.spatial.Pose2(1.0, 2.0),
      6,
      5,
      "map",
      materia.robot.navigation.OccupancyCell.Free);
    for (x in 2...4) {
      for (y in 1...3) grid.setCell(x, y, materia.robot.navigation.OccupancyCell.Occupied);
    }
    final edge = MissionOverlayView.blockedEdge(materia.robot.navigation.Costmap2(grid, 0.0, false, 0.0, 0.0));
    check(edge.length == 16, 'the blocked area has four edge runs (${edge.length / 4})');
    var total = 0.0;
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (run in 0...4) {
      final dx = edge[run * 4 + 2] - edge[run * 4];
      final dy = edge[run * 4 + 3] - edge[run * 4 + 1];
      total += Math.sqrt(dx * dx + dy * dy);
      low = Math.min(low, Math.min(edge[run * 4], edge[run * 4 + 2]));
      high = Math.max(high, Math.max(edge[run * 4], edge[run * 4 + 2]));
    }
    check(Math.abs(total - 8.0) < 1e-9 && Math.abs(low - 1.5) < 1e-9 && Math.abs(high - 3.5) < 1e-9,
      'the edge runs round the blocked area in map coordinates (length ${total}, x ${low} to ${high})');
  }

  /** How far along its route (m) the base has the box dropped ahead of it. */
  static inline final DROP_AHEAD:Float = 1.2;
}
