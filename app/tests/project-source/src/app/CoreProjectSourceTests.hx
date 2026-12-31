package app;

import RobotKitRuntime;
import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.rotateVector;
import app.headless.MateriaProjectRunner;
import app.project.ProjectDocumentSession;
import haxeon.ui.Path;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.motion.robot.JointMotionPolicy;
import materia.process.session.AssemblyRobot;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Int64;
import std.bytes.Bytes;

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
class CoreProjectSourceTests {
  static function checkCoupling(backend:Int):Void {
    final model = RobotModel("coupled assembly probe");
    final base = model.addLink(Link("base"));
    final sourceLink = model.addLink(Link("source"));
    final targetLink = model.addLink(Link("target"));
    final source = model.addJoint(Joint("source", JointType.Revolute, base, sourceLink));
    final target = model.addJoint(Joint("target", JointType.Revolute, base, targetLink));
    source.limits = JointLimits(-2, 2);
    target.limits = JointLimits(-2, 2);
    model.addCoupling(JointCoupling("gears", source.id, target.id, -2.0, 0.0));
    final simulationHarness = SimulationHarness(0.01, 1, backend);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()));
    runtime.submitPosition(0, 0.3, 1);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    final q = runtime.snapshot().q;
    check(Math.abs(q.get(0)) > 0.1 && Math.abs(q.get(1) + 2.0 * q.get(0)) < (backend == 0 ? 1e-9 : 0.02),
      'joint coupling tracks on backend $backend: ${q.get(0)}, ${q.get(1)}');
    simulationHarness.dispose();
  }

  static function checkLinkCollision(backend:Int, enabled:Bool):Void {
    final model = RobotModel("generated part collision probe");
    model.addLink(Link("part"));
    model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    final simulationHarness = SimulationHarness(0.01, 1, backend);

    final simulation = simulationHarness.simulation;
    simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 1.0],
      {linkCollisionBoxes: [enabled ? [0.5, 0.5, 0.5] : null]});
    final box = simulationHarness.spawnBox([0.0, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    final height = simulationHarness.objectPose(box).position[2];
    check(if (enabled) height > 0.5 else if (backend == 1) height < 0.25 else height < -1.0,
      'link collision ${enabled ? "on" : "off"} on backend $backend: $height');
    simulationHarness.dispose();
  }

  static function checkHullCollision(backend:Int, enabled:Bool):Void {
    final model = RobotModel("convex link collision probe");
    model.addLink(Link("part"));
    model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    final vertices:Array<Float> = [];
    for (index in 0...8) {
      vertices.push((index & 1) == 0 ? -0.5 : 0.5);
      vertices.push((index & 2) == 0 ? -0.5 : 0.5);
      vertices.push((index & 4) == 0 ? -0.5 : 0.5);
    }
    if (enabled) {
      model.links[0]
        .collisionShapes.push(materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Convex(vertices)));
    }
    final simulationHarness = SimulationHarness(0.01, 1, backend);

    final simulation = simulationHarness.simulation;
    simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 1.0]);
    final box = simulationHarness.spawnBox([0.0, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    final height = simulationHarness.objectPose(box).position[2];
    check(if (enabled) height > 0.5 else if (backend == 1) height < 0.25 else height < -1.0,
      'hull link collision ${enabled ? "on" : "off"} on backend $backend: $height');
    simulationHarness.dispose();
  }

  static function checkWedgeContact():Void {
    final model = RobotModel("wedge hull probe");
    model.addLink(Link("wedge"));
    model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    final wedge = [-0.5, -0.5, -0.5, 0.5, -0.5, -0.5, -0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, 0.5, -0.5, -0.5, 0.5, 0.5];
    model.links[0].collisionShapes
      .push(materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Convex(wedge)));
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final simulationHarness = SimulationHarness(0.01, 1, backend);

      final simulation = simulationHarness.simulation;
      simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()),
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0]);
      final box = simulationHarness.spawnBox([0.35, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
      for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
      final height = simulationHarness.objectPose(box).position[2];
      check(backend == ApplicationSimulation.DETERMINISTIC ? height > 0.5 : height < 0.5,
        'wedge contact differs from its bounding box on backend $backend: $height');
      simulationHarness.dispose();
    }
  }

  static function checkMachinePartHullCollision(vertices:Array<Float>, scale:Float):Void {
    check(vertices != null && vertices.length >= 12 && vertices.length % 3 == 0,
      "MachineKit part provides a collision hull");
    final count = (vertices.length / 3).toInt();
    var centerX = 0.0;
    var centerY = 0.0;
    var bottom = Math.POSITIVE_INFINITY;
    for (index in 0...count) {
      centerX += vertices[index * 3];
      centerY += vertices[index * 3 + 1];
      bottom = Math.min(bottom, vertices[index * 3 + 2]);
    }
    centerX /= count;
    centerY /= count;
    final hull:Array<Float> = [];
    var top = Math.NEGATIVE_INFINITY;
    for (index in 0...count) {
      hull.push((vertices[index * 3] - centerX) * scale);
      hull.push((vertices[index * 3 + 1] - centerY) * scale);
      final z = 1.0 + (vertices[index * 3 + 2] - bottom) * scale;
      hull.push(z);
      top = Math.max(top, z);
    }
    final model = RobotModel("MachineKit part hull probe");
    model.addLink(Link("part"));
    model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    for (backend in [ApplicationSimulation.DETERMINISTIC,
      ApplicationSimulation.MUJOCO]) {
      for (enabled in [true, false]) {
        model.links[0].collisionShapes = enabled
          ? [materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Convex(hull))] : [];
        final simulationHarness = SimulationHarness(0.01, 1, backend);

        final simulation = simulationHarness.simulation;
        simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()),
          [0.0, 0.0, 0.0],
          [0.0, 0.0, 0.0, 1.0]);
        final box = simulationHarness.spawnBox([0.0, 0.0, top + 0.5], [0.05, 0.05, 0.05], true, 1.0);
        for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
        final height = simulationHarness.objectPose(box).position[2];
        check(if (enabled) height > 0.8 else if (backend == ApplicationSimulation.MUJOCO) height < 0.25 else height
          < 0.0,
          'MachineKit part collision ${enabled ? "on" : "off"} on backend $backend: $height');
        simulationHarness.dispose();
      }
    }
  }

  public static function checkBackgroundLaunch(root:String):Void {
    final manifest =
      std.fs.Files.canonical(root
      + "/app/tests/fixtures/project-variants/materia.mission.project.hxon").unwrap().toString();
    // Each editor keeps its layout in a file of its own: the user's saved workspace neither shapes the test nor is changed by it.
    final workspace =
      std.process.Environment.temporaryDirectory().join("materia-background-launch-"
      + std.process.Environment.id()).toString();
    final editor = EditorApp(null, workspace + "-1.json");
    check(!editor.openingProject() && editor.scene.items().length == 0, "an editor starts with an empty scene");
    editor.openProjectInBackground(manifest);
    check(editor.openingProject() && editor.scene.items().length == 0,
      "a launch project is queued and nothing is built before the first frame");
    // A launch with a project goes straight to the model; the Start page (transient) stays closed.
    check(!editor.workspace.isOpen("start"), "a launch project does not open the Start page");
    final deadline = std.time.Clock.unixTime() + 600.0;
    while (editor.openingProject() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.openingProject(), "the launch project finishes building");
    check(editor.session.projectReference != null && editor.scene.items().length > 0,
      "tick() opens the launch project once its build ends");
    check(materia.machine.sim.ui.MachineArtifactState.existing(editor.session)?.missions != null,
      "the launch project brings its mission");
    editor.dispose();
    final missing = EditorApp(null, workspace + "-2.json");
    missing.openProjectInBackground(std.fs.Files.canonical(root).unwrap().toString()
      + "/no-such-project/materia.project.hxon");
    final failedBy = std.time.Clock.unixTime() + 60.0;
    while (missing.openingProject() && std.time.Clock.unixTime() < failedBy) {
      missing.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!missing.openingProject() && missing.scene.items().length == 0,
      "a launch project that cannot build ends the wait and leaves the empty scene");
    check(missing.logLines.any(line -> line.contains("Could not open")),
      "a failed launch says why in the log");
    missing.dispose();
    for (editorIndex in 1...3) _ = std.fs.Files.remove(std.fs.Path.of(workspace + "-" + editorIndex + ".json"));
  }

  static function checkJointMotionPolicy():Void {
    final policy = JointMotionPolicy(3.0, 12.0, 0.4, 1.5);
    final mechanical = JointLimits(-1.0, 1.0, 0.7, 10.0, 0.2);
    final rotary = policy.rates(JointType.Revolute, mechanical);
    final linear = policy.rates(JointType.Prismatic, mechanical);
    if (rotary.velocity != 0.7
      || rotary.acceleration != 0.2 || rotary.jerk != 12.0 || linear.acceleration != 0.2 || linear.jerk
      != 1.5) {
      throw "Joint-motion policy must respect hardware caps and distinguish angular from linear rates";
    }
    final withoutAcceleration = JointLimits(-1.0, 1.0, 0.7);
    if (policy.rates(JointType.Revolute, withoutAcceleration).acceleration != 3.0 || policy.rates(JointType.Prismatic,
      withoutAcceleration).acceleration != 0.4) {
      throw "Unrated acceleration must use the explicit requested motion policy";
    }
    var zeroRejected = false;
    try {
      policy.rates(JointType.Revolute, JointLimits(-1.0, 1.0, 0.7, 10.0, 0.0));
    } catch (_:Exception) {
      zeroRejected = true;
    }
    if (!zeroRejected) throw "A zero hardware acceleration cap must forbid motion";
    var missingRejected = false;
    try {
      policy.rates(JointType.Revolute, JointLimits(-1.0, 1.0));
    } catch (_:Exception) {
      missingRejected = true;
    }
    if (!missingRejected) throw "Joint-motion policy must not fabricate a mechanical speed cap";
  }

  /** The kit-level checks and the generated-project editor session round trip. */
  public static function checkCore(root:String):Void {
    checkJointMotionPolicy();
    // Four joints and two segments distinguish per-joint stopping limits from
    // per-segment storage, including the constructor's default path.
    final stationary = [0.0, 0.0, 0.0, 0.0];
    final shortPlan = [for (i in 0...2) TrajectorySegment(Int64.ofInt(i * 100000000),
      Int64.ofInt(100000000),
      [for (_ in stationary) [0.0]])];
    final defaultStops = ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(1), Int64.ofInt(0),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: stationary,
        velocity: stationary,
        acceleration: stationary
      }, shortPlan);
    check(defaultStops.controlAcceleration.length == 4,
      "default stopping acceleration has one entry per joint, independent of segment count");
    final explicitStops = ExecutionPlanSubmission(Int64.ofInt(2), Int64.ofInt(1), Int64.ofInt(0),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: stationary,
        velocity: stationary,
        acceleration: stationary
      }, shortPlan, {
        endsAtRest: true,
        jerkUnchecked: false,
        controlAcceleration: [1.0, 2.0, 3.0, 4.0]
      });
    check(explicitStops.controlAcceleration.get(3) == 4.0,
      "explicit stopping acceleration accepts all four joints in a two-segment plan");
    final flat = Bytes.alloc(4 * 24);
    for (index in 0...4) {
      flat.setDouble(index * 24, (index & 1) == 0 ? 0.0 : 2.0);
      flat.setDouble(index * 24 + 8, (index & 2) == 0 ? 0.0 : 1.0);
      flat.setDouble(index * 24 + 16, 0.0);
    }
    final flatHull = materia.spatial.ConvexHullVertices.safeFromMesh(flat, 4, 0.5);
    check(flatHull.warning != null
      && flatHull.vertices.length == 24 && flatHull.vertices[2] == -0.25 && flatHull.vertices[14] == 0.25,
      "flat collision part uses a 0.5-unit thickened box with a warning");
    checkCoupling(0);
    checkCoupling(1);
    checkLinkCollision(0, true);
    checkLinkCollision(0, false);
    checkLinkCollision(1, true);
    checkLinkCollision(1, false);
    checkHullCollision(0, true);
    checkHullCollision(0, false);
    checkHullCollision(1, true);
    checkHullCollision(1, false);
    checkWedgeContact();
    final manifest =
      std.fs.Files.canonical(root + "/cad/examples/modeling/materia.project.hxon").unwrap().toString();
    final machineManifest =
      std.fs.Files.canonical(root + "/manufacturing/machine/examples/materia.project.hxon").unwrap().toString();
    final requirement = MateriaProjectRunner.executionRequirement(machineManifest);
    check(requirement.kind == "requires-project-code"
      && requirement.projectPath == std.fs.Files.canonical(machineManifest).unwrap().toString()
      && requirement.module != "",
      "project inspection identifies executable generator code without running it");
    final machineScene = MachineArtifacts.runner().loadProject(machineManifest, SkipExtensions);
    var hasAluminium = false;
    var hasSteel = false;
    for (part in machineScene.objects) {
      check(part.mass > 0.000001 && Math.abs(part.mass - 1.0) > 0.000001,
        "generated part mass comes from volume and material density");
      if (part.materialId == "aluminium") hasAluminium = true;
      if (part.materialId == "steel-c45") hasSteel = true;
    }
    check(hasAluminium && hasSteel, "machine preview carries distinct physical materials");
    check(machineScene.physical.parts.length > 0 && machineScene.assemblyDefinition != null,
      "machine preview keeps assembly mass properties without retaining mesh streams");
    for (part in machineScene.physical.parts) {
      check(part.collisionErrorRatio != null
        && part.collisionErrorRatio <= 0.02,
        'part ${part.id} hull support error exceeds 2% of its diagonal: ${part.collisionErrorRatio}');
    }
    checkMachinePartHullCollision(Present.of(machineScene.physical.parts[0].collisionHull),
      machineScene.physical.metresPerUnit);
    final machineDefinition:AssemblyDefinition = cast(Present.of(machineScene.assemblyDefinition), AssemblyDefinition);
    if (machineDefinition != null) {
      final translated = AssemblySimulationBridge.toRobotModel(machineDefinition, machineScene.physical);
      // Parts share their rigid body's link, so the links carry every part's material-derived mass,
      // plus the root link's 1 g placeholder.
      var parts = 0.0;
      var links = 0.0;
      for (occurrence in machineDefinition.occurrences) {
        final record = [for (item in machineScene.objects) if (item.id == "project:" + occurrence.id) item][0];
        parts += record.mass;
      }
      for (link in translated.model.links) links += link.mass;
      check(Math.abs(links - 0.001 - parts) < 1e-6,
        'assembly links keep the parts\' material-derived mass ($links, $parts)');
    }
    final machineSession = ProjectDocumentSession(false);
    final machineWorld = RobotWorld();
    final machineSimulation = ApplicationSimulation(machineWorld,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    machineSession.openGeneratedScene(machineScene.objects, {
      manifestPath: machineManifest,
      geometryBySnapshot: machineScene.geometryBySnapshot,
      assemblyDefinition: machineScene.assemblyDefinition,
      assemblyState: machineScene.assemblyState,
      localCentersByDefinition: machineScene.localCentersByDefinition,
      metresPerUnit: machineScene.metresPerUnit,
      physical: machineScene.physical,
      recipeText: machineScene.recipeDocument
    });
    check(SensorConfiguration.of(machineSession).robotModels().length == 0,
      "generated assembly starts without an unrelated sensor robot");
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "generated assembly builds in the shared simulation: " + machineSimulation.error);
    final machineAssemblyId = machineDefinition.id;
    check(machineSimulation.simulatedRobotIds().length == 1
      && machineSimulation.simulatedRobotIds()[0] == "assembly:" + machineAssemblyId,
      "assembly-only document attaches its simulated robot");
    machineSession.scene.setName(machineScene.objects[0].id, "Renamed generated part");
    machineSession.scene.setVisible(machineScene.objects[0].id, false);
    check(!machineSimulation.pending(SensorConfiguration.of(machineSession), machineSession.scene),
      "generated part name and visibility leave the physics configuration current");
    machineSession.scene.select(machineScene.objects[0].id);
    final massProperty = [for (item in machineSession.scene.properties()) if (item.id.endsWith(":mass")) item][0];
    final massEdit = PropertyBinding(massProperty,
      machineSession.scene.context()).apply(PropertyValue.Float(machineScene.objects[0].mass * 1.1));
    check(massEdit.isApplied(), "generated part mass edit applies: " + massEdit);
    check(machineSimulation.pending(SensorConfiguration.of(machineSession), machineSession.scene),
      "generated part mass requires a physics rebuild");
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "material mass change rebuilds: " + machineSimulation.error);
    check(machineSession.setAssemblyJointCoordinate("coupling", 0.2)
      && machineSimulation.pending(SensorConfiguration.of(machineSession),
      machineSession.scene),
      "assembly joint placement requires a physics rebuild");
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "updated assembly placement rebuilds: " + machineSimulation.error);
    machineSimulation.step();
    final runningFrame = machineSimulation.capturePresentationSnapshot();
    check([for (pose in runningFrame.environment) if (pose.id == machineScene.objects[0].id) pose].length == 1,
      "stepped assembly publishes generated-part poses for the viewport");
    check(machineSimulation.reset(), "assembly simulation resets");
    final resetFrame = machineSimulation.capturePresentationSnapshot();
    check([for (pose in resetFrame.environment) if (pose.id == machineScene.objects[0].id) pose].length == 0,
      "reset returns generated parts to the saved editor pose");
    machineSimulation.start();
    final applied = machineSimulation.appliedRevision;
    machineScene.physical.parts[0].volume = -1;
    check(!machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT)))
      && machineSimulation.appliedRevision == applied
      && machineSimulation.isRunning(),
      "failed assembly bridge preserves the running simulation");
    machineScene.physical.parts[0].volume = Math.abs(machineScene.physical.parts[0].volume);
    // A moving joint, so its copy is a real closure: a fixed one inside one rigid body is redundant and dropped.
    final edge = machineDefinition.joints.filter(joint -> joint.type
      != materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed)[0];
    machineDefinition.joints.push({
      id: "test-closure",
      type: edge.type,
      role: AssemblyJointRole.Closure,
      parent: edge.parent,
      parentConnector: edge.parentConnector,
      child: edge.child,
      childConnector: edge.childConnector,
      axis: edge.axis,
      limits: edge.limits,
      defaultValue: edge.defaultValue
    });
    final closureRebuilt = machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT)));
    check(!closureRebuilt && machineSimulation.error != null && machineSimulation.error.contains("closures")
      && machineSimulation.isRunning(),
      'unsupported closure reports a simulation diagnostic (rebuilt $closureRebuilt, running ${machineSimulation.isRunning()}, '
      + 'error ${machineSimulation.error})');
    machineDefinition.joints.pop();
    machineSimulation.stop();
    machineSimulation.setBackend(ApplicationSimulation.MUJOCO);
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "MachineKit assembly rebuilds on MuJoCo: " + machineSimulation.error);
    machineSimulation.step();
    final restBefore = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == machineScene.objects[0].id) pose][0];
    for (_ in 0...100) machineSimulation.step();
    final restFrame = machineSimulation.capturePresentationSnapshot();
    final restAfter = [for (pose in restFrame.environment) if (pose.id == machineScene.objects[0].id) pose][0];
    var restShift = 0.0;
    for (axis in 0...3) restShift += Math.pow(restAfter.position[axis] - restBefore.position[axis], 2);
    check(Math.sqrt(restShift) < 0.01, 'MachineKit assembly stays stable at rest: ${Math.sqrt(restShift)} metres');
    machineSimulation.start();
    check(machineSimulation.isRunning() && machineSimulation.error == null,
      "MachineKit assembly starts without a Simulation panel error");
    machineSimulation.capturePresentationSnapshot();
    machineSimulation.stop();
    var target = machineScene.objects[0];
    var dropX = 0.0;
    var dropY = 0.0;
    var dropTop = Math.NEGATIVE_INFINITY;
    // Parts ride their rigid body's link, each at its own offset there.
    final partLinks = AssemblySimulationBridge.toRobotModel(machineDefinition, machineScene.physical).partLinks;
    for (occurrence in machineDefinition.occurrences) {
      final physical = [for (part in machineScene.physical.parts) if (part.id == occurrence.definition) part][0];
      final placed = partLinks.get(occurrence.id);
      if (placed == null) continue;
      final body = restFrame.robots[0].links[placed.link];
      final linkPose = AssemblyRobot.compose({position: body.position, rotation: body.rotation}, placed.offset);
      final hull = physical.collisionHull;
      if (hull == null) continue;
      var centroidX = 0.0;
      var centroidY = 0.0;
      var top = Math.NEGATIVE_INFINITY;
      final count = (hull.length / 3).toInt();
      for (index in 0...count) {
        final point = rotateVector(hull[index * 3] * machineScene.physical.metresPerUnit,
          hull[index * 3 + 1] * machineScene.physical.metresPerUnit,
          hull[index * 3 + 2] * machineScene.physical.metresPerUnit,
          linkPose.rotation);
        centroidX += point[0];
        centroidY += point[1];
        top = Math.max(top, linkPose.position[2] + point[2]);
      }
      if (top > dropTop) {
        target = [for (part in machineScene.objects) if (part.id == "project:" + occurrence.id) part][0];
        dropX = linkPose.position[0] + centroidX / count;
        dropY = linkPose.position[1] + centroidY / count;
        dropTop = top;
      }
    }
    check(machineSession.scene.createRectangle(), "create a falling box above a MachineKit part");
    final probeId = machineSession.scene.selectedId;
    final probe = machineSession.scene.object(probeId);
    check(probe != null, "falling box was added to the generated scene");
    machineSession.scene.setDimensions(probeId, 0.05, 0.05, 0.05);
    machineSession.scene.setPositionXY(probeId, dropX, dropY);
    Present.of(probe).z = dropTop + 0.5;
    Present.of(probe).dynamicBody = true;
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "MachineKit assembly rebuilds with a falling box: " + machineSimulation.error);
    for (_ in 0...200) machineSimulation.step();
    final onPose = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == probeId) pose][0];
    final targetObject = machineSession.scene.object(target.id);
    check(targetObject != null, "target MachineKit part remains in the scene");
    Present.of(targetObject).collisionEnabled = false;
    check(machineSimulation.rebuild(SensorConfiguration.of(machineSession), machineSession.scene,
      Present.of(machineSession.extensions.get(SimulationHostServices.PROJECT))),
      "MachineKit assembly rebuilds with one part collision disabled: " + machineSimulation.error);
    for (_ in 0...200) machineSimulation.step();
    final offPose = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == probeId) pose][0];
    check(onPose.position[2] > offPose.position[2] + 0.001,
      'falling box passes through disabled MachineKit part: on=${onPose.position[2]}, off=${offPose.position[2]}');
    for (part in machineScene.objects) {
      if (part.id != target.id) {
        final unchanged = machineSession.scene.object(part.id);
        check(unchanged != null && unchanged.collisionEnabled, 'disabling ${target.id} preserves ${part.id} collision');
      }
    }
    machineSimulation.dispose();
    machineWorld.close();
    machineSession.dispose();
    final generatedScene = MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    final generated = generatedScene.objects;
    check(generated.length == 13, "project generates all excavator parts");
    final base = generated[0];
    check(generatedScene.geometryBySnapshot.exists(Present.of(base.meshSnapshot))
      && Present.of(base.meshSnapshot).startsWith("materia.artifact-part/1:"),
      "generated parts carry direct runtime geometry and a compact source identity");
    final session = ProjectDocumentSession();
    final output = "/tmp/materia-project-source-" + std.process.Environment.id() + ".materia.json";
    var stage = "open generated scene";
    try {
      session.openGeneratedScene(generated, {
        manifestPath: manifest,
        geometryBySnapshot: generatedScene.geometryBySnapshot,
        assemblyDefinition: generatedScene.assemblyDefinition,
        assemblyState: generatedScene.assemblyState,
        localCentersByDefinition: generatedScene.localCentersByDefinition,
        metresPerUnit: generatedScene.metresPerUnit,
        physical: generatedScene.physical,
        recipeText: generatedScene.recipeDocument
      });
      session.scene.select(base.id);
      check(!session.scene.canMoveObject(base.id), "assembly-owned part moves through its joints");
      session.scene.setName(base.id, "Edited generated base");
      session.scene.setVisible(base.id, false);
      check(session.scene.createRectangle(), "authored object can join project");
      stage = "transfer unsaved scene";
      final live = session.liveState();
      stage = "restore unsaved scene";
      check(!live.contains(Present.of(base.meshSnapshot)),
        "live state retains the project reference instead of embedding generated geometry");
      final restored = ProjectDocumentSession();
      {
        defer restored.dispose();
        restored.restoreLiveState(live);
        check(restored.isDirty() && restored.path == null, "unsaved project stays untitled and dirty after reload");
        check(restored.projectReference == manifest && restored.projectAssemblyDefinition != null,
          "reload keeps the generated project and assembly");
        check(SensorConfiguration.of(restored).robotModels().length == 0,
          "reload keeps a generated assembly free of an implicit sensor robot");
        final restoredBase = [for (item in restored.scene.records()) if (item.id == base.id) item][0];
        check(restored.scene.items().length == 14 && restoredBase.label == "Edited generated base"
          && !restoredBase.visible,
          "reload keeps generated field edits and authored objects");
        final previousScene = restored.scene;
        final invalid = std.json.Json.parse(live).unwrap().asObject();
        if (invalid == null) throw "expected live state object";
        final invalidFields = [for (f in invalid) if (f.name != "content") f];
        invalidFields.push(std.json.JsonField("content", std.json.JsonValue.Text("invalid scene document")));
        var failed = false;
        try restored.restoreLiveState(std.json.Json
          .print(std.json.JsonValue.Object(std.json.JsonObject.of(invalidFields))))
        catch (_:Exception) failed = true;
        check(failed && restored.scene == previousScene && restored.isDirty(),
          "failed restore leaves the current document intact");
      }
      stage = "save scene";
      session.save(output);
      final saved = std.fs.Files.readText(output).unwrap();
      final document = std.json.Json.parse(saved).unwrap().asObject();
      final project = document?.object("project");
      check(project != null && project.string("reference") != null, "saved scene keeps its project reference");
      check(!saved.contains(Present.of(base.meshSnapshot)), "saved project excludes generated mesh buffers");
      final savedEdits = project?.array("overrides");
      check(project != null && project.int("version") == 2 && savedEdits != null && savedEdits.length > 0,
        "project saves typed sparse edits");
      if (savedEdits != null) {
        for (editEntry in savedEdits) {
          final edit = editEntry.asObject();
          final prop = edit?.string("property");
          check(prop != "width" && prop != "height" && prop != "depth",
            "generated bounds are never saved as overrides");
        }
      }
      final authored = document?.array("objects");
      check(authored != null && authored.length == 1, "saved scene keeps authored objects separately");
      stage = "reopen scene";
      session.open(output);
      stage = "check reopened scene";
      check(session.projectReference == manifest, "reopen restores the source manifest");
      check(session.scene.items().length == 14, "reopen restores generated and authored membership");
      final reopenedBase = [for (item in session.scene.records()) if (item.id == base.id) item][0];
      check(reopenedBase.label == "Edited generated base" && !reopenedBase.visible,
        "reopen restores generated field edits");
      check(!session.isDirty(), "reopened project starts clean");
      session.save(output);
      check(std.fs.Files.readText(output).unwrap() == saved, "open-save-open-save is byte identical");
      final stale = std.json.Json.parse(saved).unwrap().asObject();
      final staleProject = stale?.object("project");
      final staleRemoved = staleProject?.array("removed");
      if (stale == null || staleProject == null || staleRemoved == null) throw "expected saved project";
      final nextRemoved = staleRemoved.copy();
      nextRemoved.push(std.json.JsonValue.Text("project:removed-in-generator"));
      final nextProjFields = [for (f in staleProject)
        f.name == "removed" ? std.json.JsonField("removed", std.json.JsonValue.List(nextRemoved)) : f];
      final nextRootFields = [for (f in stale)
        f.name == "project" ? std.json.JsonField("project",
        std.json.JsonValue.Object(std.json.JsonObject.of(nextProjFields))) : f];
      std.fs.Files.writeText(output,
        std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of(nextRootFields)))).unwrap();
      session.open(output);
      check(session.staleEdits().length == 1, "missing removed part is diagnostic");
      check(session.discardStaleEdits() && session.staleEdits().length == 0,
        "stale edit can be discarded through history");
      check(session.document.undo() && session.staleEdits().length == 1, "discarding stale edits is undoable");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(output).isOk()) std.fs.Files.delete(output).unwrap();
      println('Project source test failed during $stage');
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(output).isOk()) std.fs.Files.delete(output).unwrap();
  }
}
