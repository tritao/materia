package app;

import machinekit.testing.RobotArmFixture;
import machinekit.testing.RobotArmFixture.ArmBlock;
import machinekit.testing.RobotArmFixture.ArmTable;
import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import machinekit.assembly.AssemblyPreview;
import machinekit.gantry.Gantry;
import machinekit.gantry.GantryParts.GantryBoredBracket;
import machinekit.gantry.GantrySpec;
import machinekit.gantry.GantrySpec.GantryDrive;
import machinekit.robot.RobotScene;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import motionkit.path.PoseMath;
import motionkit.robot.EaikKinematics;
import motionkit.robot.ManipulatorKinematics;
import processkit.session.MissionPlayer;
import projectkit.scene.PreparedSceneCaches;
import robotkit.world.RobotWorld;
import spatialkit.Transform3;

private class OverheadArmSceneFixture extends Gantry {
  public static inline final TABLE_TOP:Float = 800;
  public static inline final TRAVEL_X:Float = 3000;
  public static inline final TRAVEL_Y:Float = 1500;
  public final arm:RobotArmFixture;
  public final workY:Float;
  public final ready:Array<Float>;

  public function new() {
    var rack:GantryDrive = Rack(2, 20, 20);
    super(new GantrySpec(TRAVEL_X,
      TRAVEL_Y,
      300,
      rack,
      rack,
      null,
      false,
      "HGH15CA",
      34,
      "HFS5-4040",
      "HFS5-4040",
      false,
      None,
      0.5,
      new machinekit.power.DcVoltage(48),
      16,
      800,
      200,
      1400,
      650), "OHA");
    arm = new RobotArmFixture(false, null, machinekit.robotics.IndustrialArmClass.Reach900, true);
    ready = [for (joint in arm.specs) joint.initial];
    workY = flangeZero.y - 550;
    var flange = cast(component("flange"), machinekit.robotics.RobotFlange);
    group("Robot");
    attach("armAdapter",
      new GantryBoredBracket("OHA-ARM-ADAPTER",
      "overhead arm adapter",
      360,
      360,
      30,
      AssemblyFrames.identity(),
      flange.pilotDiameter + 0.5),
      flangeZero,
      "flange");
    addMemberConnector("armAdapter", "arm", AssemblyFrames.axial(0, 0, 30));
    include("arm", arm);
    var floor = arm.connector("floor");
    addMate("arm-mount", "fixed", "armAdapter", "arm", "arm/" + floor.instanceId, floor.connectorName);
    for (name in arm.portNames()) {
      var port = arm.port(name, "arm");
      exposePort("arm/" + name, port.instanceId, port.portName);
    }
    group("Workholding");
    addComponent("table",
      new ArmTable(TRAVEL_X + 200, TRAVEL_Y + 200, TABLE_TOP),
      AssemblyFrames.translation(TRAVEL_X / 2, workY + TRAVEL_Y / 2, 0));
    var pad = new ArmBlock(80, 80, RobotArmFixture.PAD_HEIGHT, "rubber", "overhead station", true);
    addComponent("padPick", pad, AssemblyFrames.translation(200, workY, TABLE_TOP));
    addComponent("padPlace", pad, AssemblyFrames.translation(2800, workY + TRAVEL_Y, TABLE_TOP));
    addComponent("workpiece",
      new ArmBlock(RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_HEIGHT,
      "birch plywood",
      "overhead workpiece", true),
      AssemblyFrames.translation(200, workY, TABLE_TOP + RobotArmFixture.PAD_HEIGHT));
  }

  public static function load():GeneratedAssemblyScene {
    var cell = new OverheadArmSceneFixture();
    var scene = AssemblyPreview.scene(cell, "overhead-arm");
    function ready(x:Float, y:Float):SceneArtifactMissionStep {
      var targets:Array<SceneArtifactJointTarget> = [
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
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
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
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    var generated = new ProjectArtifactLoader(PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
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

@:access(processkit.session.MissionPlayer) @:access(processkit.session.MissionHandling) class OverheadArmTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run(root:String):Void {
    _ = root;
    var generated = OverheadArmSceneFixture.load();
    // Like G17, handling needs MuJoCo's compound-body contacts: the table is
    // part of the fixed gantry body, rather than an independent box obstacle.
    for (backend in [ApplicationSimulation.MUJOCO]) {
      var session = new ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      var simulation = new ApplicationSimulation(new RobotWorld());
      simulation.setBackend(backend);
      defer {
        simulation.clear();
        session.dispose();
      }
      check(simulation.rebuild(session.sensors, session.scene, session), "Overhead arm builds: " + simulation.error);
      var mission = processkit.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "Overhead arm has no mission";
      var channel = ProjectSourceTestSupport.singleHandlingChannel(mission);
      var runner = ProjectSourceTestSupport.handlingRunner(mission, channel);
      var solver = cast(runner.motion.compiler.solver, ManipulatorKinematics);
      var indices = runner.motion.jointIndices;
      check(indices.length == 9, "XYZ gantry and six-axis arm share one logical motion group");
      function axis(name:String):Int {
        for (index in 0...indices.length) {
          if (Present.of(mission).robot.model.joints[indices[index]].name == name)
            return index;
        }
        throw 'Overhead arm lacks external axis $name';
      }
      var xyz = [axis("x"), axis("y"), axis("z")];
      check([for (external in solver.manipulator.external) if (external) external].length == 3,
        "The planner derives all three external axes");
      for (index in xyz) check(solver.manipulator.external[index], "Gantry translations are external coordinates");
      // Check the entire tabletop, including its 100 mm border beyond the
      // gantry travel. Each station holds its external axes during handling.
      var definition = generated.assemblyDefinition;
      if (definition == null) throw "Overhead arm lacks its mechanical definition";
      var state = new cadkit.modeling.AssemblyState(definition);
      var pick = state.worldConnector("padPick", "top");
      var workY = pick.y / 1000;
      var inverse = new EaikKinematics(solver.manipulator);
      var reference = solver.forward(runner.home);
      var reachChecks = 0;
      for (x in [-0.1, 0.75, 1.5, 2.25, 3.1]) {
        for (y in [-0.1, 0.75, 1.6]) {
          var seed = runner.home.copy();
          seed[xyz[0]] = Math.max(0.0, Math.min(3.0, x));
          seed[xyz[1]] = Math.max(0.0, Math.min(1.5, y));
          seed[xyz[2]] = 0.15;
          var target = new Transform3(x,
            workY + y,
            pick.z / 1000 + 0.05,
            reference.qx,
            reference.qy,
            reference.qz,
            reference.qw);
          var reached = inverse.solvePose(target, seed, runner.motion.compiler.ikTolerance);
          check(reached != null, 'The inverted arm reaches tabletop station ($x,$y)');
          if (reached == null) throw "Missing table reach witness";
          check(PoseMath.distance(solver.forward(reached), target) < 1e-8, "Analytic reach agrees with compiled FK");
          for (index in 0...reached.length) {
            var limits = solver.manipulator.group.limitsOf(index);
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
      var work = [for (part in simulation.capturePresentationSnapshot().environment) if (part.id
        == "project:workpiece") part];
      check(work.length == 1
        && Math.abs(work[0].position[0] - 2.8) < 0.005 && Math.abs(work[0].position[1] - workY - 1.5) < 0.005,
        "The carried part reaches the far table corner");
      var make = mission.handling.makeRunner.get(channel);
      if (make == null) throw "Overhead arm cannot create coordinated motion";
      coordinated(simulation, mission, make().motion, xyz, channel, backend);
      println('overhead arm ($backend): $reachChecks table reach witnesses, two stations, checked coordinated XYZ motion');
    }
  }

  static function coordinated(simulation:ApplicationSimulation,
      mission:MissionPlayer,
      motion:motionkit.robot.ManipulatorMotion,
      xyz:Array<Int>,
      channel:String,
      backend:Int):Void {
    var solver = cast(motion.compiler.solver, ManipulatorKinematics);
    var entry = [for (_ in 0...motion.jointIndices.length) 0.0];
    entry[xyz[0]] = 0.2;
    entry[xyz[1]] = 0.1;
    entry[xyz[2]] = 0.05;
    motion.run(new motionkit.program.MotionProgram([motionkit.program.MotionOp.MoveJ(motionkit.program.MoveTarget.JointTarget(entry),
      new motionkit.MotionOptions(),
      motionkit.program.Blend.ExactStop)]));
    var deadline = Present.of(simulation.activeSession()).simulationTime() + 180;
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < deadline) {
      motion.update(simulation.timestep);
      simulation.step();
    }
    check(motion.completed && motion.failure == null, "Overhead coordinated entry: " + motion.failure);
    var start = solver.forward(entry);
    var delta = [2.6, 1.2, -0.15];
    var stop = new Transform3(start.x + delta[0],
      start.y + delta[1],
      start.z + delta[2],
      start.qx,
      start.qy,
      start.qz,
      start.qw);
    var path = new motionkit.path.PosePath(motionkit.robot.HandlingPlanRunner.FRAME,
      [new motionkit.path.PoseLine(new motionkit.path.PoseWaypoint(start, 0.002, 0.02),
      new motionkit.path.PoseWaypoint(stop, 0.002, 0.02),
      motionkit.path.OrientationPolicy.FreeAboutTool,
      0.1,
      0.08)]);
    check(path.length() > 2 * 1.2, "Coordinated travel exceeds twice the arm's conservative reach");
    solver.preferredPosture = entry;
    // A narrow moving external corridor exercises all three axes without a
    // Cartesian product over the whole table at every 2 mm task sample.
    var rule:(Int, Float, Transform3) -> Array<motionkit.robot.ExternalAxisGrid.ExternalAxisRange> = (sample,
      distance, pose) -> {
        var fraction = distance / path.length();
        var widths = [0.02, 0.01, 0.005];
        return [for (axis in 0...3) {
          var centre = entry[xyz[axis]] + (axis == 2 ? -delta[axis] : delta[axis]) * fraction;
          new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(xyz[axis],
            centre - widths[axis], centre + widths[axis], 3);
        }];
      };
    var sampling = new motionkit.robot.CandidateProblem.CandidateSamplingOptions(8, 3, 8, true, [], rule);
    // Fitted gantry hardware has a nominal 3 mm gap. A stated 2 mm planning
    // margin leaves positive room for the continuous displacement certificate.
    var scene = mission.collisionScene(cast(solver.manipulator, robotkit.manipulation.Manipulator), []);
    scene.description.setGroupMargins(collisionkit.CollisionMarginClass.Tool,
      collisionkit.CollisionMarginClass.Air,
      0.002,
      0.0005);
    var clearance = scene.clearance(() -> new collisionkit.native.NativeCollisionWorld());
    var closest = clearance.closest(entry);
    if (closest != null)
      println('overhead entry clearance: ${closest.a} / ${closest.b}, ${closest.distance} m, requires ${closest.required} m');
    var compiler =
      motion.compiler.withJointPathPlanner(new motionkit.robot.StructuredJointPathPlanner(solver.manipulator,
      sampling,
      null,
      clearance,
      8,
      false,
      null,
      null,
      null,
      0,
      solver));
    motion = new motionkit.robot.ManipulatorMotion(motion.robot,
      compiler,
      _ -> null,
      () -> ({events: [], overflow: false}),
      motion.jointIndices);
    var numericBefore = solver.manipulator.numericSolveCount();
    var analytic = new EaikKinematics(solver.manipulator);
    function branch(q:Array<Float>):Int return analytic.analytic.configuration
      .branch([for (index in analytic.analytic.chain.armIndices) q[index]]);
    var initialBranch = branch(entry);
    defer clearance.world.dispose();
    motion.run(new motionkit.program.MotionProgram([motionkit.program.MotionOp.FollowPath(path,
      motionkit.robot.HandlingPlanRunner.FRAME,
      0.08,
      [])]));
    var previous = entry.copy(), last = entry.copy(), worst = 0.0, margin = Math.POSITIVE_INFINITY, jump = 0.0;
    deadline = Present.of(simulation.activeSession()).simulationTime() + 180;
    var lengthSquared = delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2];
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < deadline) {
      motion.update(simulation.timestep);
      simulation.step();
      var feedback = mission.robot.robot.snapshot().positions;
      last = [for (index in motion.jointIndices) feedback.get(index)];
      check(branch(last) == initialBranch, "Inverted motion preserves its geometric IK branch");
      check(clearance.violation(last) == null, "Coordinated feedback clears the arm, gantry and table");
      var tip = mission.toolContact(channel);
      var t = Math.max(0.0,
        Math.min(1.0,
        ((tip.x - start.x) * delta[0] + (tip.y - start.y) * delta[1] + (tip.z - start.z) * delta[2])
        / lengthSquared));
      worst = Math.max(worst,
        Math.sqrt(Math.pow(tip.x - start.x - t * delta[0],
        2) + Math.pow(tip.y - start.y - t * delta[1], 2) + Math.pow(tip.z - start.z - t * delta[2],
        2)));
      for (index in 0...last.length) {
        if (!solver.manipulator.external[index]) {
          var limits = solver.manipulator.group.limitsOf(index);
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
    var wrist = analytic.analytic.chain.armIndices[5];
    check(Math.abs(last[wrist] - entry[wrist]) < 1.0, "Coordinated motion retains its wrist winding");
    check(solver.manipulator.numericSolveCount() == numericBefore, "Supported inverted motion uses analytic IK");
    println('overhead arm ($backend): ${path.length()} m coordinated path, ${worst*1000} mm error, $margin rad margin, $jump rad arm step');
  }
}
