package app;

import app.Present;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import app.project.ProjectDocumentSession;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.gantry.Gantry;
import materia.machine.gantry.GantryParts.GantryBoredBracket;
import materia.machine.gantry.GantrySpec;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.cadbridge.robot.RobotScene;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.motion.path.PoseMath;
import materia.motion.robot.EaikKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.process.session.MissionPlayer;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.robot.world.RobotWorld;
import materia.spatial.Transform3;

private class OverheadArmSceneFixture extends Gantry {
  public static inline final TABLE_TOP:Float = 800;
  public static inline final TRAVEL_X:Float = 3000;
  public static inline final TRAVEL_Y:Float = 1500;
  public final arm:RobotArmFixture;
  public final workY:Float;
  public final ready:Array<Float>;

  public function new() {
    final rack:GantryDrive = Rack(2, 20, 20);
    super(GantrySpec(TRAVEL_X,
      TRAVEL_Y,
      300,
      {
        driveX: rack,
        driveY: rack,
        dualY: false,
        railProfile: "HGH15CA",
        motorFrame: 34,
        supplyVoltage: materia.machine.control.power.DcVoltage(48),
        frontExtension: 800,
        sideExtension: 200,
        frameLift: 1400,
        toolReach: 650
      }), "OHA");
    arm = RobotArmFixture(false, null, materia.machine.robotics.IndustrialArmClass.Reach900, true);
    ready = [for (joint in arm.specs) joint.initial];
    workY = flangeZero.y - 550;
    final flange = cast(component("flange"), materia.machine.robotics.RobotFlange);
    group("Robot");
    attach("armAdapter",
      GantryBoredBracket("OHA-ARM-ADAPTER",
      "overhead arm adapter",
      {width: 360, depth: 360, height: 30},
      {face: AssemblyFrames.identity(), clearanceDiameter: flange.pilotDiameter + 0.5}),
      flangeZero,
      "flange");
    addMemberConnector("armAdapter", "arm", AssemblyFrames.axial(0, 0, 30));
    include("arm", arm);
    final floor = arm.connector("floor");
    addMate("arm-mount", "fixed", "armAdapter", "arm", "arm/" + floor.instanceId, floor.connectorName);
    for (name in arm.portNames()) {
      final port = arm.port(name, "arm");
      exposePort("arm/" + name, port.instanceId, port.portName);
    }
    group("Workholding");
    addComponent("table",
      ArmTable(TRAVEL_X + 200, TRAVEL_Y + 200, TABLE_TOP),
      AssemblyFrames.translation(TRAVEL_X / 2, workY + TRAVEL_Y / 2, 0));
    final pad = ArmBlock(80, 80, RobotArmFixture.PAD_HEIGHT, "rubber", "overhead station", true);
    addComponent("padPick", pad, AssemblyFrames.translation(200, workY, TABLE_TOP));
    addComponent("padPlace", pad, AssemblyFrames.translation(2800, workY + TRAVEL_Y, TABLE_TOP));
    addComponent("workpiece",
      ArmBlock(RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_HEIGHT,
      "birch plywood",
      "overhead workpiece", true),
      AssemblyFrames.translation(200, workY, TABLE_TOP + RobotArmFixture.PAD_HEIGHT));
  }

  public static function load():MachineScene {
    final cell = OverheadArmSceneFixture();
    var scene = AssemblyPreview.scene(cell, "overhead-arm");
    function ready(x:Float, y:Float):SceneArtifactMissionStep {
      final targets:Array<SceneArtifactJointTarget> = [
        {joint: "x", position: x / 1000},
        {joint: "y", position: y / 1000},
        {joint: "z", position: 0.15}
      ];
      for (index in 0...cell.arm.specs.length) {
        targets.push({
          joint: "arm/" + cell.arm.specs[index].id,
          position: cell.ready[index]
        });
      }
      return {kind: "moveJoints", at: {occurrence: "arm/tool/cup", connector: "contact"}, joints: targets};
    }
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      mobileBase: scene.mobileBase,
      missions: [{
        loop: false,
        steps: [
          ready(200, 0),
          {kind: "pick", at: {occurrence: "workpiece", connector: "top"}},
          ready(200, 0),
          ready(2800, 1500),
          {kind: "place", at: {occurrence: "padPlace", connector: "top"}},
          ready(2800, 1500)
        ]
      }],
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project
    };
    final generated = MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
    var found = false;
    for (record in generated.objects) {
      if (record.id == "project:workpiece") {
        record.dynamicBody = true;
        found = true;
      }
    }
    if (!found) throw 'Overhead arm fixture is missing dynamic part "workpiece"';
    return generated;
  }
}

@:access(materia.process.session.MissionPlayer) @:access(materia.process
  .session.MissionHandling) class OverheadArmTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run(root:String):Void {
    _ = root;
    final generated = OverheadArmSceneFixture.load();
    // Like G17, handling needs MuJoCo's compound-body contacts: the table is
    // part of the fixed gantry body, rather than an independent box obstacle.
    for (backend in [ApplicationSimulation.MUJOCO]) {
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "Overhead arm builds: " + simulation.error);
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "Overhead arm has no mission";
      final channel = ProjectSourceTestSupport.singleHandlingChannel(mission);
      final runner = ProjectSourceTestSupport.handlingRunner(mission, channel);
      final solver = cast(runner.motion.compiler.solver, ManipulatorKinematics);
      final indices = runner.motion.jointIndices;
      check(indices.length == 9, "XYZ gantry and six-axis arm share one logical motion group");
      function axis(name:String):Int {
        for (index in 0...indices.length) {
          if (Present.of(mission).robot.model.joints[indices[index]].name == name)
            return index;
        }
        throw 'Overhead arm lacks external axis $name';
      }
      final xyz = [axis("x"), axis("y"), axis("z")];
      check([for (external in solver.manipulator.external) if (external) external].length == 3,
        "The planner derives all three external axes");
      for (index in xyz) check(solver.manipulator.external[index], "Gantry translations are external coordinates");
      // Check the entire tabletop, including its 100 mm border beyond the
      // gantry travel. Each station holds its external axes during handling.
      final definition = generated.assemblyDefinition;
      if (definition == null) throw "Overhead arm lacks its mechanical definition";
      final state = materia.cad.modeling.AssemblyState(definition);
      final pick = state.worldConnector("padPick", "top");
      final workY = pick.y / 1000;
      final inverse = EaikKinematics(solver.manipulator);
      final reference = solver.forward(runner.home);
      var reachChecks = 0;
      for (x in [-0.1, 0.75, 1.5, 2.25, 3.1]) {
        for (y in [-0.1, 0.75, 1.6]) {
          final seed = runner.home.copy();
          seed[xyz[0]] = Math.max(0.0, Math.min(3.0, x));
          seed[xyz[1]] = Math.max(0.0, Math.min(1.5, y));
          seed[xyz[2]] = 0.15;
          final target = Transform3(x,
            workY + y,
            pick.z / 1000 + 0.05,
            reference.qx,
            reference.qy,
            reference.qz,
            reference.qw);
          final reached = inverse.solvePose(target, seed, runner.motion.compiler.ikTolerance);
          check(reached != null, 'The inverted arm reaches tabletop station ($x,$y)');
          if (reached == null) throw "Missing table reach witness";
          check(PoseMath.distance(solver.forward(reached), target) < 1e-8, "Analytic reach agrees with compiled FK");
          for (index in 0...reached.length) {
            final limits = solver.manipulator.group.limitsOf(index);
            check(reached[index] >= limits.lower && reached[index] <= limits.upper,
              "Table reach respects physical joint limits");
          }
          reachChecks++;
        }
      }
      var lastDone = 0;
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < 600) {
        simulation.step();
        check(mission.failure == null, "Overhead positioning mission: " + mission.failure);
        if (mission.completed > lastDone) {
          lastDone = mission.completed;
          println('overhead arm ($backend): positioning step $lastDone at ${Present.of(simulation.activeSession()).simulationTime()} s');
        }
      }
      check(mission.finished && mission.completed == 6, "Both overhead table stations complete");
      final work = [for (part in simulation.capturePresentationSnapshot().environment) if (part.id
        == "project:workpiece") part];
      check(work.length == 1
        && Math.abs(work[0].position[0] - 2.8) < 0.005 && Math.abs(work[0].position[1] - workY - 1.5) < 0.005,
        "The carried part reaches the far table corner");
      final make = mission.handling.makeRunner.get(channel);
      if (make == null) throw "Overhead arm cannot create coordinated motion";
      coordinated(simulation, mission, make().motion, xyz, channel, backend);
      println('overhead arm ($backend): $reachChecks table reach witnesses, two stations, checked coordinated XYZ motion');
    }
  }

  static function coordinated(simulation:ApplicationSimulation,
      mission:MissionPlayer,
      motion:materia.motion.robot.ManipulatorMotion,
      xyz:Array<Int>,
      channel:String,
      backend:Int):Void {
    final solver = cast(motion.compiler.solver, ManipulatorKinematics);
    final entry = [for (_ in 0...motion.jointIndices.length) 0.0];
    entry[xyz[0]] = 0.2;
    entry[xyz[1]] = 0.1;
    entry[xyz[2]] = 0.05;
    motion.run(materia.motion.program.MotionProgram([materia.motion
      .program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(entry),
      materia.motion.MotionOptions(),
      materia.motion.program.Blend.ExactStop)]));
    var deadline = Present.of(simulation.activeSession()).simulationTime() + 180;
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < deadline) {
      motion.update(simulation.timestep);
      simulation.step();
    }
    check(motion.completed && motion.failure == null, "Overhead coordinated entry: " + motion.failure);
    final start = solver.forward(entry);
    final delta = [2.6, 1.2, -0.15];
    final stop = Transform3(start.x + delta[0],
      start.y + delta[1],
      start.z + delta[2],
      start.qx,
      start.qy,
      start.qz,
      start.qw);
    final path = materia.motion.path.PosePath(materia.motion.robot.HandlingPlanRunner.FRAME,
      [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(start, 0.002, 0.02),
      materia.motion.path.PoseWaypoint(stop, 0.002, 0.02),
      materia.motion.path.OrientationPolicy.FreeAboutTool,
      0.1,
      0.08)]);
    check(path.length() > 2 * 1.2, "Coordinated travel exceeds twice the arm's conservative reach");
    solver.preferredPosture = entry;
    // A narrow moving external corridor exercises all three axes without a
    // Cartesian product over the whole table at every 2 mm task sample.
    final rule:(Int, Float, Transform3) -> Array<materia.motion.robot.ExternalAxisGrid.ExternalAxisRange> = (sample,
      distance, pose) -> {
        final fraction = distance / path.length();
        final widths = [0.02, 0.01, 0.005];
        return [for (axis in 0...3) {
          final centre = entry[xyz[axis]] + (axis == 2 ? -delta[axis] : delta[axis]) * fraction;
          materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(xyz[axis],
            centre - widths[axis], centre + widths[axis], 3);
        }];
      };
    final sampling = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(8, 3, 8, true,
      {externalRule: rule});
    // Fitted gantry hardware has a nominal 3 mm gap. A stated 2 mm planning
    // margin leaves positive room for the continuous displacement certificate.
    final scene = mission.collisionScene(cast(solver.manipulator, materia.robot.manipulation.Manipulator), []);
    scene.description.setGroupMargins(materia.collision.CollisionMarginClass.Tool,
      materia.collision.CollisionMarginClass.Air,
      0.002,
      0.0005);
    final clearance = scene.clearance(() -> materia.collision.native.NativeCollisionWorld());
    final closest = clearance.closest(entry);
    if (closest != null)
      println('overhead entry clearance: ${closest.a} / ${closest.b}, ${closest.distance} m, requires ${closest.required} m');
    final compiler =
      motion.compiler.withJointPathPlanner(materia.motion.robot.StructuredJointPathPlanner(solver.manipulator,
      sampling,
      null,
      clearance,
      {preferenceSource: solver}));
    motion = materia.motion.robot.ManipulatorMotion(motion.robot,
      compiler,
      _ -> null,
      () -> ({events: [], overflow: false}),
      motion.jointIndices);
    final numericBefore = solver.manipulator.numericSolveCount();
    final analytic = EaikKinematics(solver.manipulator);
    function branch(q:Array<Float>):Int return analytic.analytic.configuration
      .branch([for (index in analytic.analytic.chain.armIndices) q[index]]);
    final initialBranch = branch(entry);
    defer clearance.world.dispose();
    motion.run(materia.motion.program.MotionProgram([materia.motion.program.MotionOp.FollowPath(path,
      materia.motion.robot.HandlingPlanRunner.FRAME,
      0.08,
      [])]));
    var previous = entry.copy();
    var last = entry.copy();
    var worst = 0.0;
    var margin = Math.POSITIVE_INFINITY;
    var jump = 0.0;
    deadline = Present.of(simulation.activeSession()).simulationTime() + 180;
    final lengthSquared = delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2];
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < deadline) {
      motion.update(simulation.timestep);
      simulation.step();
      final feedback = mission.robot.robot.snapshot().positions;
      last = [for (index in motion.jointIndices) feedback.get(index)];
      check(branch(last) == initialBranch, "Inverted motion preserves its geometric IK branch");
      check(clearance.violation(last) == null, "Coordinated feedback clears the arm, gantry and table");
      final tip = mission.toolContact(channel);
      final t = Math.max(0.0,
        Math.min(1.0,
        ((tip.x - start.x) * delta[0] + (tip.y - start.y) * delta[1] + (tip.z - start.z) * delta[2])
        / lengthSquared));
      worst = Math.max(worst,
        Math.sqrt(Math.pow(tip.x - start.x - t * delta[0],
        2) + Math.pow(tip.y - start.y - t * delta[1], 2) + Math.pow(tip.z - start.z - t * delta[2],
        2)));
      for (index in 0...last.length) {
        if (!solver.manipulator.external[index]) {
          final limits = solver.manipulator.group.limitsOf(index);
          margin = Math.min(margin, Math.min(last[index] - limits.lower, limits.upper - last[index]));
          jump = Math.max(jump, Math.abs(last[index] - previous[index]));
        }
      }
      previous = last.copy();
    }
    check(motion.completed && motion.failure == null, "Overhead coordinated path: " + motion.failure);
    println('overhead tracking: path ${worst*1000} mm, endpoint ${PoseMath.distance(solver.forward(last),stop)*1000} mm');
    check(PoseMath.distance(solver.forward(last), stop) < 0.002 && worst < 0.002,
      "Coordinated TCP remains within 2 mm");
    for (axis in 0...3) {
      check(Math.abs(last[xyz[axis]] - entry[xyz[axis]]) > 0.8 * Math.abs(delta[axis]),
        "Each external axis supplies most of its corresponding task travel");
    }
    check(margin > 0.15 && jump < 0.05,
      'Inverted arm retains posture margin and avoids branch jumps ($margin margin, $jump jump)');
    final wrist = analytic.analytic.chain.armIndices[5];
    check(Math.abs(last[wrist] - entry[wrist]) < 1.0, "Coordinated motion retains its wrist winding");
    check(solver.manipulator.numericSolveCount() == numericBefore, "Supported inverted motion uses analytic IK");
    println('overhead arm ($backend): ${path.length()} m coordinated path, ${worst*1000} mm error, $margin rad margin, $jump rad arm step');
  }
}
