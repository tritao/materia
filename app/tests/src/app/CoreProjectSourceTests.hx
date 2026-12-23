package app;

import RobotKitRuntime;
import app.ApplicationSimulation;
import app.Main.ReferenceEditorApp;
import app.MateriaProjectRunner;
import app.ProjectDocumentSession;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.rotateVector;
import cadbridge.AssemblySimulationBridge;
import haxeon.ui.Path;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import motionkit.robot.JointMotionPolicy;
import processkit.session.AssemblyRobot;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;
import robotkit.world.RobotWorld;
import std.Int64;
import std.bytes.Bytes;

@:access(processkit.session.MissionPlayer)
@:access(processkit.session.MissionHandling)
@:access(processkit.session.MissionWelding)
@:access(motionkit.robot.ManipulatorMotion)
@:access(motionkit.robot.PlanExecutor)
@:access(processkit.WeldingPlanRunner)
@:access(app.ApplicationSimulation)
@:access(robotkit.control.CellSignalBus)
@:access(app.Main.ReferenceEditorApp)
@:access(processkit.session.CellSignals)
@:access(robotkit.runtime.RuntimeRobotAdapter)
@:access(toolpathkit.motion.ToolpathPlayer)
@:access(toolpathkit.motion.CncProgramPlayer)
class CoreProjectSourceTests {
  static function checkCoupling(backend:Int):Void {
    var model = new RobotModel("coupled assembly probe");
    var base = model.addLink(new Link("base"));
    var sourceLink = model.addLink(new Link("source"));
    var targetLink = model.addLink(new Link("target"));
    var source = model.addJoint(new Joint("source", JointType.Revolute, base, sourceLink));
    var target = model.addJoint(new Joint("target", JointType.Revolute, base, targetLink));
    source.limits = new JointLimits(-2, 2);
    target.limits = new JointLimits(-2, 2);
    model.addCoupling(new JointCoupling("gears", source.id, target.id, -2.0, 0.0));
    var simulationHarness = new SimulationHarness(0.01, 1, backend);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()));
    runtime.submitPosition(0, 0.3, 1);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    var q = runtime.snapshot().q;
    check(Math.abs(q.get(0)) > 0.1 && Math.abs(q.get(1) + 2.0 * q.get(0)) < (backend == 0 ? 1e-9 : 0.02),
      'joint coupling tracks on backend $backend: ${q.get(0)}, ${q.get(1)}');
    simulationHarness.dispose();
  }

  static function checkLinkCollision(backend:Int, enabled:Bool):Void {
    var model = new RobotModel("generated part collision probe");
    model.addLink(new Link("part"));
    model.collisionApproximation = robotkit.model.CollisionApproximation.None;
    var simulationHarness = new SimulationHarness(0.01, 1, backend);

    var simulation = simulationHarness.simulation;
    simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 1.0],
      null,
      [enabled ? [0.5, 0.5, 0.5] : null]);
    var box = simulationHarness.spawnBox([0.0, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    var height = simulationHarness.objectPose(box).position[2];
    check(enabled ? height > 0.5 : (backend == 1 ? height < 0.25 : height < -1.0),
      'link collision ${enabled ? "on" : "off"} on backend $backend: $height');
    simulationHarness.dispose();
  }

  static function checkHullCollision(backend:Int, enabled:Bool):Void {
    var model = new RobotModel("convex link collision probe");
    model.addLink(new Link("part"));
    model.collisionApproximation = robotkit.model.CollisionApproximation.None;
    var vertices:Array<Float> = [];
    for (index in 0...8) {
      vertices.push((index & 1) == 0 ? -0.5 : 0.5);
      vertices.push((index & 2) == 0 ? -0.5 : 0.5);
      vertices.push((index & 4) == 0 ? -0.5 : 0.5);
    }
    if (enabled) model.links[0]
      .collisionShapes.push(new robotkit.model.CollisionShape(collisionkit.CollisionGeometry.Convex(vertices)));
    var simulationHarness = new SimulationHarness(0.01, 1, backend);

    var simulation = simulationHarness.simulation;
    simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 1.0]);
    var box = simulationHarness.spawnBox([0.0, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    var height = simulationHarness.objectPose(box).position[2];
    check(enabled ? height > 0.5 : (backend == 1 ? height < 0.25 : height < -1.0),
      'hull link collision ${enabled ? "on" : "off"} on backend $backend: $height');
    simulationHarness.dispose();
  }

  static function checkWedgeContact():Void {
    var model = new RobotModel("wedge hull probe");
    model.addLink(new Link("wedge"));
    model.collisionApproximation = robotkit.model.CollisionApproximation.None;
    var wedge = [-0.5, -0.5, -0.5, 0.5, -0.5, -0.5, -0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, 0.5, -0.5, -0.5, 0.5, 0.5];
    model.links[0].collisionShapes
      .push(new robotkit.model.CollisionShape(collisionkit.CollisionGeometry.Convex(wedge)));
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      var simulationHarness = new SimulationHarness(0.01, 1, backend);

      var simulation = simulationHarness.simulation;
      simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()),
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0]);
      var box = simulationHarness.spawnBox([0.35, 0.0, 1.25], [0.1, 0.1, 0.1], true, 1.0);
      for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
      var height = simulationHarness.objectPose(box).position[2];
      check(backend == ApplicationSimulation.DETERMINISTIC ? height > 0.5 : height < 0.5,
        'wedge contact differs from its bounding box on backend $backend: $height');
      simulationHarness.dispose();
    }
  }

  static function checkMachinePartHullCollision(vertices:Array<Float>, scale:Float):Void {
    check(vertices != null && vertices.length >= 12 && vertices.length % 3 == 0,
      "MachineKit part provides a collision hull");
    var count = (vertices.length / 3).toInt();
    var centerX = 0.0, centerY = 0.0, bottom = Math.POSITIVE_INFINITY;
    for (index in 0...count) {
      centerX += vertices[index * 3];
      centerY += vertices[index * 3 + 1];
      bottom = Math.min(bottom, vertices[index * 3 + 2]);
    }
    centerX /= count;
    centerY /= count;
    var hull:Array<Float> = [];
    var top = Math.NEGATIVE_INFINITY;
    for (index in 0...count) {
      hull.push((vertices[index * 3] - centerX) * scale);
      hull.push((vertices[index * 3 + 1] - centerY) * scale);
      var z = 1.0 + (vertices[index * 3 + 2] - bottom) * scale;
      hull.push(z);
      top = Math.max(top, z);
    }
    var model = new RobotModel("MachineKit part hull probe");
    model.addLink(new Link("part"));
    model.collisionApproximation = robotkit.model.CollisionApproximation.None;
    for (backend in [ApplicationSimulation.DETERMINISTIC,
      ApplicationSimulation.MUJOCO]) for (enabled in [true, false]) {
      model.links[0].collisionShapes = enabled
        ? [new robotkit.model.CollisionShape(collisionkit.CollisionGeometry.Convex(hull))] : [];
      var simulationHarness = new SimulationHarness(0.01, 1, backend);

      var simulation = simulationHarness.simulation;
      simulation.addRobotAtPose(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()),
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0]);
      var box = simulationHarness.spawnBox([0.0, 0.0, top + 0.5], [0.05, 0.05, 0.05], true, 1.0);
      for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
      var height = simulationHarness.objectPose(box).position[2];
      check(enabled ? height > 0.8 : (backend == ApplicationSimulation.MUJOCO ? height < 0.25 : height < 0.0),
        'MachineKit part collision ${enabled ? "on" : "off"} on backend $backend: $height');
      simulationHarness.dispose();
    }
  }

  public static function checkBackgroundLaunch(root:String):Void {
    var manifest =
      std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/robot-arm/materia.project.hxd").unwrap().toString();
    // Each editor keeps its layout in a file of its own: the user's saved workspace neither shapes the test nor is changed by it.
    var workspace =
      std.process.Environment.temporaryDirectory().join("materia-background-launch-"
      + std.process.Environment.id()).toString();
    var editor = new ReferenceEditorApp(null, workspace + "-1.json");
    check(!editor.openingProject() && editor.scene.items().length == 0, "an editor starts with an empty scene");
    editor.openProjectInBackground(manifest);
    check(editor.openingProject() && editor.scene.items().length == 0,
      "a launch project is queued and nothing is built before the first frame");
    // A launch with a project goes straight to the model; the Start page (transient) stays closed.
    check(!editor.workspace.isOpen("start"), "a launch project does not open the Start page");
    var deadline = std.time.Clock.unixTime() + 600.0;
    while (editor.openingProject() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.openingProject(), "the launch project finishes building");
    check(editor.session.projectReference != null && editor.scene.items().length > 0,
      "tick() opens the launch project once its build ends");
    check(editor.session.missions != null, "the launch project brings its mission");
    editor.dispose();
    var missing = new ReferenceEditorApp(null, workspace + "-2.json");
    missing.openProjectInBackground(std.fs.Files.canonical(root).unwrap().toString()
      + "/no-such-project/materia.project.hxd");
    var failedBy = std.time.Clock.unixTime() + 60.0;
    while (missing.openingProject() && std.time.Clock.unixTime() < failedBy) {
      missing.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!missing.openingProject() && missing.scene.items().length == 0,
      "a launch project that cannot build ends the wait and leaves the empty scene");
    check(missing.logLines.any(line -> line.indexOf("Could not open") >= 0),
      "a failed launch says why in the log");
    missing.dispose();
    for (editorIndex in 1...3) _ = std.fs.Files.remove(std.fs.Path.of(workspace + "-" + editorIndex + ".json"));
  }

  static function checkJointMotionPolicy():Void {
    var policy = new JointMotionPolicy(3.0, 12.0, 0.4, 1.5);
    var mechanical = new JointLimits(-1.0, 1.0, 0.7, 10.0, 0.2);
    var rotary = policy.rates(JointType.Revolute, mechanical);
    var linear = policy.rates(JointType.Prismatic, mechanical);
    if (rotary.velocity != 0.7
      || rotary.acceleration != 0.2 || rotary.jerk != 12.0 || linear.acceleration != 0.2 || linear.jerk
      != 1.5) throw "Joint-motion policy must respect hardware caps and distinguish angular from linear rates";
    var withoutAcceleration = new JointLimits(-1.0, 1.0, 0.7);
    if (policy.rates(JointType.Revolute, withoutAcceleration).acceleration != 3.0 || policy.rates(JointType.Prismatic,
      withoutAcceleration).acceleration != 0.4)
      throw "Unrated acceleration must use the explicit requested motion policy";
    var zeroRejected = false;
    try {
      policy.rates(JointType.Revolute, new JointLimits(-1.0, 1.0, 0.7, 10.0, 0.0));
    } catch (_:Exception) {
      zeroRejected = true;
    }
    if (!zeroRejected) throw "A zero hardware acceleration cap must forbid motion";
    var missingRejected = false;
    try {
      policy.rates(JointType.Revolute, new JointLimits(-1.0, 1.0));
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
    var stationary = [0.0, 0.0, 0.0, 0.0];
    var shortPlan = [for (i in 0...2) new TrajectorySegment(Int64.ofInt(i * 100000000),
      Int64.ofInt(100000000),
      [for (_ in stationary)[0.0]])];
    var defaultStops = new ExecutionPlanSubmission(Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(0),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      stationary,
      stationary,
      stationary,
      shortPlan);
    check(defaultStops.controlAcceleration.length == 4,
      "default stopping acceleration has one entry per joint, independent of segment count");
    var explicitStops = new ExecutionPlanSubmission(Int64.ofInt(2),
      Int64.ofInt(1),
      Int64.ofInt(0),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      stationary,
      stationary,
      stationary,
      shortPlan,
      null,
      null,
      null,
      null,
      null,
      true,
      null,
      false,
      null,
      [1.0, 2.0, 3.0, 4.0]);
    check(explicitStops.controlAcceleration.get(3) == 4.0,
      "explicit stopping acceleration accepts all four joints in a two-segment plan");
    var flat = Bytes.alloc(4 * 24);
    for (index in 0...4) {
      flat.setDouble(index * 24, (index & 1) == 0 ? 0.0 : 2.0);
      flat.setDouble(index * 24 + 8, (index & 2) == 0 ? 0.0 : 1.0);
      flat.setDouble(index * 24 + 16, 0.0);
    }
    var flatHull = cadkit.ConvexHullVertices.safeFromMesh(flat, 4, 0.5);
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
    var manifest =
      std.fs.Files.canonical(root + "/core/cadkit/examples/modeling/materia.project.hxd").unwrap().toString();
    var machineManifest =
      std.fs.Files.canonical(root + "/manufacturing/machinekit/examples/materia.project.hxd").unwrap().toString();
    var requirement = MateriaProjectRunner.executionRequirement(machineManifest);
    check(requirement.kind == "requires-project-code"
      && requirement.projectPath == std.fs.Files.canonical(machineManifest).unwrap().toString()
      && requirement.module.length > 0,
      "project inspection identifies executable generator code without running it");
    var machineScene = MateriaProjectRunner.loadProject(machineManifest);
    var hasAluminium = false, hasSteel = false;
    for (part in machineScene.objects) {
      check(part.mass > 0.000001 && Math.abs(part.mass - 1.0) > 0.000001,
        "generated part mass comes from volume and material density");
      if (part.materialId == "aluminium") hasAluminium = true;
      if (part.materialId == "steel-c45") hasSteel = true;
    }
    check(hasAluminium && hasSteel, "machine preview carries distinct physical materials");
    check(machineScene.physical.parts.length > 0 && machineScene.assemblyDefinition != null,
      "machine preview keeps assembly mass properties without retaining mesh streams");
    for (part in machineScene.physical.parts) check(part.collisionErrorRatio != null
      && part.collisionErrorRatio <= 0.02,
      'part ${part.id} hull support error exceeds 2% of its diagonal: ${part.collisionErrorRatio}');
    checkMachinePartHullCollision(Present.of(machineScene.physical.parts[0].collisionHull),
      machineScene.physical.metresPerUnit);
    var machineDefinition:AssemblyDefinition = cast(Present.of(machineScene.assemblyDefinition), AssemblyDefinition);
    if (machineDefinition != null) {
      var translated = AssemblySimulationBridge.toRobotModel(machineDefinition, machineScene.physical);
      // Parts share their rigid body's link, so the links carry every part's material-derived mass,
      // plus the root link's 1 g placeholder.
      var parts = 0.0, links = 0.0;
      for (occurrence in machineDefinition.occurrences) {
        var record = [for (item in machineScene.objects) if (item.id == "project:" + occurrence.id) item][0];
        parts += record.mass;
      }
      for (link in translated.model.links) links += link.mass;
      check(Math.abs(links - 0.001 - parts) < 1e-6,
        'assembly links keep the parts\' material-derived mass ($links, $parts)');
    }
    var machineSession = new ProjectDocumentSession(null, false);
    var machineWorld = new RobotWorld();
    var machineSimulation = new ApplicationSimulation(machineWorld);
    machineSession.openGeneratedScene(machineScene.objects,
      machineManifest,
      machineScene.geometryBySnapshot,
      machineScene.assemblyDefinition,
      machineScene.assemblyState,
      machineScene.localCentersByDefinition,
      machineScene.metresPerUnit,
      machineScene.physical,
      machineScene.recipeDocument);
    check(machineSession.sensors.robotModels().length == 0,
      "generated assembly starts without an unrelated sensor robot");
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "generated assembly builds in the shared simulation: " + machineSimulation.error);
    var machineAssemblyId = machineDefinition.id;
    check(machineSimulation.simulatedRobotIds().length == 1
      && machineSimulation.simulatedRobotIds()[0] == "assembly:" + machineAssemblyId,
      "assembly-only document attaches its simulated robot");
    machineSession.scene.setName(machineScene.objects[0].id, "Renamed generated part");
    machineSession.scene.setVisible(machineScene.objects[0].id, false);
    check(!machineSimulation.pending(machineSession.sensors, machineSession.scene),
      "generated part name and visibility leave the physics configuration current");
    machineSession.scene.select(machineScene.objects[0].id);
    var massProperty = [for (item in machineSession.scene.properties()) if (item.id.endsWith(":mass")) item][0];
    var massEdit = new PropertyBinding(massProperty,
      machineSession.scene.context()).apply(PropertyValue.Float(machineScene.objects[0].mass * 1.1));
    check(massEdit.isApplied(), "generated part mass edit applies: " + massEdit);
    check(machineSimulation.pending(machineSession.sensors, machineSession.scene),
      "generated part mass requires a physics rebuild");
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "material mass change rebuilds: " + machineSimulation.error);
    check(machineSession.setAssemblyJointCoordinate("coupling", 0.2)
      && machineSimulation.pending(machineSession.sensors,
      machineSession.scene),
      "assembly joint placement requires a physics rebuild");
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "updated assembly placement rebuilds: " + machineSimulation.error);
    machineSimulation.step();
    var runningFrame = machineSimulation.capturePresentationSnapshot();
    check([for (pose in runningFrame.environment) if (pose.id == machineScene.objects[0].id) pose].length == 1,
      "stepped assembly publishes generated-part poses for the viewport");
    check(machineSimulation.reset(), "assembly simulation resets");
    var resetFrame = machineSimulation.capturePresentationSnapshot();
    check([for (pose in resetFrame.environment) if (pose.id == machineScene.objects[0].id) pose].length == 0,
      "reset returns generated parts to the saved editor pose");
    machineSimulation.start();
    var applied = machineSimulation.appliedRevision;
    machineScene.physical.parts[0].volume = -1;
    check(!machineSimulation.rebuild(machineSession.sensors, machineSession.scene,
      machineSession) && machineSimulation.appliedRevision == applied && machineSimulation.isRunning(),
      "failed assembly bridge preserves the running simulation");
    machineScene.physical.parts[0].volume = Math.abs(machineScene.physical.parts[0].volume);
    // A moving joint, so its copy is a real closure: a fixed one inside one rigid body is redundant and dropped.
    var edge = machineDefinition.joints.filter(joint -> joint.type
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
    var closureRebuilt = machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession);
    check(!closureRebuilt && machineSimulation.error != null && machineSimulation.error.indexOf("closures") >= 0
      && machineSimulation.isRunning(),
      'unsupported closure reports a simulation diagnostic (rebuilt $closureRebuilt, running ${machineSimulation.isRunning()}, '
      + 'error ${machineSimulation.error})');
    machineDefinition.joints.pop();
    machineSimulation.stop();
    machineSimulation.setBackend(ApplicationSimulation.MUJOCO);
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "MachineKit assembly rebuilds on MuJoCo: " + machineSimulation.error);
    machineSimulation.step();
    var restBefore = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == machineScene.objects[0].id) pose][0];
    for (_ in 0...100) machineSimulation.step();
    var restFrame = machineSimulation.capturePresentationSnapshot();
    var restAfter = [for (pose in restFrame.environment) if (pose.id == machineScene.objects[0].id) pose][0];
    var restShift = 0.0;
    for (axis in 0...3) restShift += Math.pow(restAfter.position[axis] - restBefore.position[axis], 2);
    check(Math.sqrt(restShift) < 0.01, 'MachineKit assembly stays stable at rest: ${Math.sqrt(restShift)} metres');
    machineSimulation.start();
    check(machineSimulation.isRunning() && machineSimulation.error == null,
      "MachineKit assembly starts without a Simulation panel error");
    machineSimulation.capturePresentationSnapshot();
    machineSimulation.stop();
    var target = machineScene.objects[0];
    var dropX = 0.0, dropY = 0.0, dropTop = Math.NEGATIVE_INFINITY;
    // Parts ride their rigid body's link, each at its own offset there.
    var partLinks = AssemblySimulationBridge.toRobotModel(machineDefinition, machineScene.physical).partLinks;
    for (occurrence in machineDefinition.occurrences) {
      var physical = [for (part in machineScene.physical.parts) if (part.id == occurrence.definition) part][0];
      var placed = partLinks.get(occurrence.id);
      if (placed == null) continue;
      var body = restFrame.robots[0].links[placed.link];
      var linkPose = AssemblyRobot.compose({position: body.position, rotation: body.rotation}, placed.offset);
      var hull = physical.collisionHull;
      if (hull == null) continue;
      var centroidX = 0.0, centroidY = 0.0;
      var top = Math.NEGATIVE_INFINITY;
      var count = (hull.length / 3).toInt();
      for (index in 0...count) {
        var point = rotateVector(hull[index * 3] * machineScene.physical.metresPerUnit,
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
    var probeId = machineSession.scene.selectedId;
    var probe = machineSession.scene.object(probeId);
    check(probe != null, "falling box was added to the generated scene");
    machineSession.scene.setDimensions(probeId, 0.05, 0.05, 0.05);
    machineSession.scene.setPositionXY(probeId, dropX, dropY);
    Present.of(probe).z = dropTop + 0.5;
    Present.of(probe).dynamicBody = true;
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "MachineKit assembly rebuilds with a falling box: " + machineSimulation.error);
    for (_ in 0...200) machineSimulation.step();
    var onPose = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == probeId) pose][0];
    var targetObject = machineSession.scene.object(target.id);
    check(targetObject != null, "target MachineKit part remains in the scene");
    Present.of(targetObject).collisionEnabled = false;
    check(machineSimulation.rebuild(machineSession.sensors, machineSession.scene, machineSession),
      "MachineKit assembly rebuilds with one part collision disabled: " + machineSimulation.error);
    for (_ in 0...200) machineSimulation.step();
    var offPose = [for (pose in machineSimulation.capturePresentationSnapshot().environment) if (pose.id
      == probeId) pose][0];
    check(onPose.position[2] > offPose.position[2] + 0.001,
      'falling box passes through disabled MachineKit part: on=${onPose.position[2]}, off=${offPose.position[2]}');
    for (part in machineScene.objects) if (part.id != target.id) {
      var unchanged = machineSession.scene.object(part.id);
      check(unchanged != null && unchanged.collisionEnabled, 'disabling ${target.id} preserves ${part.id} collision');
    }
    machineSimulation.dispose();
    machineWorld.close();
    machineSession.dispose();
    var generatedScene = MateriaProjectRunner.loadProject(manifest);
    var generated = generatedScene.objects;
    check(generated.length == 13, "project generates all excavator parts");
    var base = generated[0];
    check(generatedScene.geometryBySnapshot.exists(Present.of(base.meshSnapshot))
      && Present.of(base.meshSnapshot).startsWith("materia.artifact-part/1:"),
      "generated parts carry direct runtime geometry and a compact source identity");
    var session = new ProjectDocumentSession();
    var output = "/tmp/materia-project-source-" + std.process.Environment.id() + ".materia.json";
    var stage = "open generated scene";
    try {
      session.openGeneratedScene(generated,
        manifest,
        generatedScene.geometryBySnapshot,
        generatedScene.assemblyDefinition,
        generatedScene.assemblyState,
        generatedScene.localCentersByDefinition,
        generatedScene.metresPerUnit,
        generatedScene.physical,
        generatedScene.recipeDocument);
      session.scene.select(base.id);
      check(!session.scene.canMoveObject(base.id), "assembly-owned part moves through its joints");
      session.scene.setName(base.id, "Edited generated base");
      session.scene.setVisible(base.id, false);
      check(session.scene.createRectangle(), "authored object can join project");
      stage = "transfer unsaved scene";
      var live = session.liveState();
      stage = "restore unsaved scene";
      check(live.indexOf(Present.of(base.meshSnapshot)) < 0,
        "live state retains the project reference instead of embedding generated geometry");
      var restored = new ProjectDocumentSession();
      try {
        restored.restoreLiveState(live);
        check(restored.isDirty() && restored.path == null, "unsaved project stays untitled and dirty after reload");
        check(restored.projectReference == manifest && restored.projectAssemblyDefinition != null,
          "reload keeps the generated project and assembly");
        check(restored.sensors.robotModels().length == 0,
          "reload keeps a generated assembly free of an implicit sensor robot");
        var restoredBase = [for (item in restored.scene.records()) if (item.id == base.id) item][0];
        check(restored.scene.items().length == 14 && restoredBase.label == "Edited generated base"
          && !restoredBase.visible,
          "reload keeps generated field edits and authored objects");
        var previousScene = restored.scene;
        var invalid = std.json.Json.parse(live).unwrap().asObject();
        if (invalid == null) throw "expected live state object";
        var invalidFields = [for (f in invalid) if (f.name != "content") f];
        invalidFields.push(new std.json.JsonField("content", std.json.JsonValue.Text("invalid scene document")));
        var failed = false;
        try restored.restoreLiveState(std.json.Json
          .print(std.json.JsonValue.Object(std.json.JsonObject.of(invalidFields))))
        catch (_:Exception) failed = true;
        check(failed && restored.scene == previousScene && restored.isDirty(),
          "failed restore leaves the current document intact");
      } catch (error:Exception) {
        restored.dispose();
        throw error;
      }
      restored.dispose();
      stage = "save scene";
      session.save(output);
      var saved = std.fs.Files.readText(output).unwrap();
      var document = std.json.Json.parse(saved).unwrap().asObject();
      var project = document == null ? null : document.object("project");
      check(project != null && project.string("reference") != null, "saved scene keeps its project reference");
      check(saved.indexOf(Present.of(base.meshSnapshot)) < 0, "saved project excludes generated mesh buffers");
      var savedEdits = project == null ? null : project.array("overrides");
      check(project != null && project.int("version") == 2 && savedEdits != null && savedEdits.length > 0,
        "project saves typed sparse edits");
      if (savedEdits != null) for (editEntry in savedEdits) {
        var edit = editEntry.asObject();
        var prop = edit == null ? null : edit.string("property");
        check(prop != "width" && prop != "height" && prop != "depth",
          "generated bounds are never saved as overrides");
      }
      var authored = document == null ? null : document.array("objects");
      check(authored != null && authored.length == 1, "saved scene keeps authored objects separately");
      stage = "reopen scene";
      session.open(output);
      stage = "check reopened scene";
      check(session.projectReference == manifest, "reopen restores the source manifest");
      check(session.scene.items().length == 14, "reopen restores generated and authored membership");
      var reopenedBase = [for (item in session.scene.records()) if (item.id == base.id) item][0];
      check(reopenedBase.label == "Edited generated base" && !reopenedBase.visible,
        "reopen restores generated field edits");
      check(!session.isDirty(), "reopened project starts clean");
      session.save(output);
      check(std.fs.Files.readText(output).unwrap() == saved, "open-save-open-save is byte identical");
      var stale = std.json.Json.parse(saved).unwrap().asObject();
      var staleProject = stale == null ? null : stale.object("project");
      var staleRemoved = staleProject == null ? null : staleProject.array("removed");
      if (stale == null || staleProject == null || staleRemoved == null) throw "expected saved project";
      var nextRemoved = staleRemoved.copy();
      nextRemoved.push(std.json.JsonValue.Text("project:removed-in-generator"));
      var nextProjFields = [for (f in staleProject)
        f.name == "removed" ? new std.json.JsonField("removed", std.json.JsonValue.List(nextRemoved)) : f];
      var nextRootFields = [for (f in stale)
        f.name == "project" ? new std.json.JsonField("project",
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
