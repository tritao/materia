package tests;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cadbridge.AssemblyToolPartition;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.sim.runtime.AssemblyRobotBuilder;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.motion.event.EventValue;
import materia.process.session.AssemblyRobot;
import materia.process.session.CellSignals;
import materia.process.session.MissionSessionProvider;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import materia.robot.world.RobotWorld;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Int64;

/** Physical runtime ownership before the mission exchange state machine is enabled. */
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.process.session.MissionPlayer)
class ToolRuntimeTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function main():Int {
    measuredSignalBus();
    for (backend in [SimulationSpace.DETERMINISTIC, SimulationSpace.MUJOCO]) ToolProcessRuntimeTests.run(backend);
    for (backend in [SimulationSpace.DETERMINISTIC, SimulationSpace.MUJOCO]) run(backend);
    println("Independent CAD tool runtimes passed on both backends");
    return 0;
  }

  static function measuredSignalBus():Void {
    var publications = 0;
    var measured:Null<EventValue> = EventValue.Digital(true);
    final bus = CellSignals([
      {
        name: "locked",
        from: {controller: "cabinet", port: "lock-copy"},
        to: {controller: "arm", port: "lock-sensor"},
        analog: false
      },
      {
        name: "ready",
        from: {controller: "cabinet", port: "ready"},
        to: {controller: "arm", port: "ready"},
        analog: false
      }
    ],
      () -> 1.0,
      (_, _) -> EventValue.Digital(false),
      (_, _, _, _, _) -> publications++,
      null,
      (controller, channel) -> controller == "arm" && channel == "locked" ? {value: measured} : null);
    bus.feed();
    check(publications == 1 && (switch bus.input("arm", "locked") {
      case Digital(on): on;
      case _: false;
    }), "ordinary cabinet wires cannot overwrite or retime a measured changer input");
    check(switch bus.input("arm", "lock-sensor") {
      case Digital(on): on;
      case _: false;
    }, "destination port aliases resolve to the same physical input");
    measured = null;
    bus.feed();
    check(publications == 2 && bus.input("arm", "locked") == null && bus.input("arm", "lock-sensor") == null,
      "unavailable physical feedback stays unavailable instead of becoming a fresh false input");
  }

  static function run(backend:Int):Void {
    final cad = AssemblyModel("m");
    final ids = ["base", "arm", "head-a", "axis-a", "head-b", "axis-b"];
    for (id in ids) {
      cad.add(id);
      cad.connector(id, "mount", AssemblyFrames.identity());
      cad.connector(id, "tcp", AssemblyFrames.identity());
    }
    cad.connector("arm", "flange", AssemblyFrames.translation(0.5, 0, 0));
    cad.connector("base", "dock-a", AssemblyFrames.translation(-0.4, 0, 0));
    cad.connector("base", "dock-b", AssemblyFrames.translation(-0.8, 0, 0));
    cad.mateOnAxis("arm-travel",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "arm", connector: "mount"},
      AssemblyVector(1, 0, 0),
      0,
      {lower: -1, upper: 1, velocity: 1, effort: 100, acceleration: 2, overtravel: 0.01});
    cad.addSwitch({
      id: "arm-home",
      joint: "arm-travel",
      part: "base",
      connector: "mount",
      trigger: "arm",
      triggerConnector: "mount",
      role: "home",
      side: -1,
      trip: 0.0,
      hysteresis: 0.001,
      repeatability: 0.0,
      seed: 1
    });
    cad.mate("mount-a", "fixed", "arm", "flange", "head-a", "mount");
    cad.mate("mount-b", "fixed", "base", "dock-b", "head-b", "mount");
    for (suffix in ["a", "b"]) {
      cad.mateOnAxis("joint-" + suffix,
        "revolute",
        {occurrence: "head-" + suffix, connector: "mount"},
        {occurrence: "axis-" + suffix, connector: "mount"},
        AssemblyVector(0, 0, 1),
        0,
        {lower: -1, upper: 1, velocity: 2, effort: 5});
    }
    final definition = cad.definition("independent-tools");
    final saved = materia.cad.modeling.AssemblyState(definition);
    saved.setJoint("joint-a", 0.1);
    final centers = Map<String, Array<Float>>();
    for (id in ids) centers.set(id, [0.0, 0.0, 0.0]);
    final generated = MachineScene {
      objects = [for (id in ids) materia.project.scene.SceneObjectData {
        id = "project:" + id,
        label = id,
        type = "rectangle",
        x = 0.0,
        y = 0.0,
        z = 0.0,
        width = 0.1,
        height = 0.1,
        depth = 0.1,
        collisionEnabled = false,
        dynamicBody = false,
        mass = 1.0,
        red = 0.5,
        green = 0.5,
        blue = 0.5,
        visible = true
      }],
      geometryBySnapshot = Map(),
      assemblyDefinition = definition,
      assemblyState = saved.record(),
      localCentersByDefinition = centers,
      metresPerUnit = 1.0,
      recipeDocument = null,
      physical = {
        metresPerUnit: 1.0,
        parts: [for (id in ids) {
          id: id,
          materialId: "machined-steel",
          volume: 0.001,
          density: 1000.0,
          centerOfMass: [0.0, 0.0, 0.0],
          inertia: [1e-6, 0.0, 0.0, 0.0, 1e-6, 0.0, 0.0, 0.0, 1e-6]
        }]
      },
      robotTools = [for (suffix in ["a", "b"]) {
        kind: "suction",
        members: ["head-" + suffix, "axis-" + suffix],
        contact: {occurrence: "head-" + suffix, connector: "tcp"},
        channel: "vacuum-" + suffix,
        sensor: "pressure-" + suffix
      }],
      missions = [{
        steps: [{kind: "changeTool", targetToolId: "b"}],
        powerUpOffsets: [{joint: "arm-travel", offset: 0.125}],
        toolChanger: {
          master: {occurrence: "arm", connector: "flange"},
          lockOutput: "lock",
          lockedInput: "locked",
          identityInputs: ["identity-0", "identity-1"],
          initialToolId: "a",
          maximumObservationAgeSeconds: 0.1,
          tools: [for (i in 0...2) {
            id: i == 0 ? "a" : "b",
            channel: "vacuum-" + (i == 0 ? "a" : "b"),
            occurrence: i == 0 ? "head-a" : "head-b",
            connector: "mount",
            identityCode: i + 1,
            dock: {occurrence: "base", connector: i == 0 ? "dock-a" : "dock-b"}
          }]
        }
      }]
    };
    final document = ProjectDocumentSession(false);
    final harness = SimulationHarness(0.001, 4, backend);
    defer {
      harness.dispose();
      document.dispose();
    }
    document.openGeneratedProject(generated, "");
    automaticStartup(document, backend);
    final legacyHarness = SimulationHarness(0.001, 4, backend);
    {
      defer legacyHarness.dispose();
      final legacy = AssemblyRobotBuilder.add(legacyHarness.simulation,
        EditorSceneSimulationHost.of(document.scene),
        Present.of(document.extensions.get(SimulationHostServices.PROJECT)),
        definition, {
          supportsClosures: backend == SimulationSpace.MUJOCO,
          revision: 1,
          robotIndex: 0
        });
      var mass = 0.0;
      for (link in legacy.model.links) mass += link.mass;
      check(!legacy.model.floatingBase && legacy.parts.length == ids.length && legacy.model.joints.length == 3
        && Math.abs(mass - 6.001) < 1e-9,
        "ordinary assembly startup retains its complete CAD bodies and fixed anchor");
      legacy.runtime.submitPosition(1, 0.2, 1);
      for (tick in 1...1001) legacyHarness.step(Int64.ofInt(tick * 1000000));
      check(legacy.runtime.snapshot().faultCode == 0,
        "ordinary assembly startup still supports its original joint actuation");
    }
    final split = AssemblyToolPartition.split(definition, ["head-a", "head-b"], saved.record());
    final arm = AssemblyRobotBuilder.add(harness.simulation,
      EditorSceneSimulationHost.of(document.scene),
      Present.of(document.extensions.get(SimulationHostServices.PROJECT)),
      split.armDefinition, {
        supportsClosures: backend == SimulationSpace.MUJOCO,
        revision: 1,
        robotIndex: 0,
        savedState: split.armState
      });
    final tools:Array<AssemblyRobot> = [];
    for (i in 0...split.tools.length) {
      final source = split.tools[i];
      tools.push(AssemblyRobotBuilder.add(harness.simulation,
        EditorSceneSimulationHost.of(document.scene),
        Present.of(document.extensions.get(SimulationHostServices.PROJECT)),
        source.definition, {
          supportsClosures: backend == SimulationSpace.MUJOCO,
          revision: 1,
          robotIndex: i + 1,
          floating: source
        }));
    }
    check(arm.parts.length == 2 && tools[0].parts.length == 2 && tools[1].parts.length == 2,
      "each CAD body belongs to exactly one physical runtime");
    for (i in 0...2) {
      final suffix = i == 0 ? "a" : "b";
      final other = i == 0 ? "b" : "a";
      check(tools[i].model.floatingBase && tools[i].model.joints.length == 1
        && tools[i].model.joints[0].id == "joint-" + suffix, "tool owns only its internal joint");
      check(tools[i].blueprint.sensorById("pressure-" + suffix) != null
        && tools[i].blueprint.sensorById("pressure-" + other) == null,
        "tool feedback binds to its own runtime");
      check([for (c in tools[i].blueprint.channels) if (c.id == "vacuum-" + suffix) c].length == 1
        && [for (c in tools[i].blueprint.channels) if (c.id == "vacuum-" + other) c].length == 0,
        "process outputs belong only to their physical tool runtime");
    }
    final armLink = arm.part("project:arm").linkIndex;
    final toolRoot = [for (link in tools[0].model.links) link.id].indexOf(tools[0].rootLink);
    try harness.simulation.createRobotFixedFollower(0, armLink, 1, toolRoot) catch (error:Exception)
      throw 'Manual tool mount on backend $backend (arm link $armLink, tool root $toolRoot): $error';
    final parked = harness.simulation.linkPose(2, 0);
    final dock = harness.spawnBox(parked.position, [0.01, 0.01, 0.01]);
    harness.simulation.createRobotBodyFixedFollower(dock, 2, 0);
    tools[0].runtime.submitPosition(0, 0.2, 1);
    for (tick in 1...2001) harness.step(Int64.ofInt(tick * 1000000));
    final observed = tools[0].runtime.snapshot();
    check(observed.faultCode == 0 && Math.abs(observed.q.get(0) - 0.2) < 0.02,
      "a mounted tool's own runtime actuates its CAD joint");
    final still = harness.simulation.linkPose(2, 0);
    for (axis in 0...3) {
      check(Math.abs(still.position[axis] - parked.position[axis]) < 1e-5,
        "the other floating tool stays physically parked at its dock");
    }
  }

  static function automaticStartup(document:ProjectDocumentSession, backend:Int):Void {
    final world = RobotWorld();
    final application = ApplicationSimulation(world, backend,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer application.dispose();
    check(application.rebuild(SensorConfiguration.of(document), document.scene,
      Present.of(document.extensions.get(SimulationHostServices.PROJECT))),
      "automatic changer startup: " + application.error);
    check(application.simulatedIds.length == 3 && application.assemblyParts.length == 6
      && application.simulatedObjects.length == 0,
      "normal startup creates one arm and two tools without duplicate environment bodies");
    final simulation = application.simulation;
    final space = application.space;
    if (simulation == null || space == null) throw "Automatic startup has no physical session";
    final manager = application.toolRuntimes;
    if (manager == null || manager.feedback.length != 1) throw "Automatic changer has no measured feedback";
    final feedback = manager.feedback[0];
    final locked = feedback.lock.observation();
    check(locked.locked && locked.toolId == "a" && locked.sourceTimestampNs == Int64.ofInt(0),
      "startup identity and lock come from the native mounted tool on the original physics clock");
    feedback.lock.unlock(Int64.ofInt(0));
    check(feedback.lock.observation().locked, "a command alone does not manufacture a new lock acquisition");
    space.session.step();
    final unlocked = feedback.lock.observation();
    check(!unlocked.locked && unlocked.toolId == "a" && Int64.compare(unlocked.sourceTimestampNs,
      locked.sourceTimestampNs) > 0,
      "unlock input changes on a measured physics tick while the attached identity remains present");
    feedback.lock.lock(unlocked.sourceTimestampNs);
    space.session.step();
    check(feedback.lock.observation().locked, "relocking is confirmed by a subsequent physical acquisition");
    final mounted = simulation.linkPose(1, 0);
    final parked = simulation.linkPose(2, 0);
    check(Math.abs(mounted.position[0] - 0.625) < 1e-9 && Math.abs(parked.position[0] + 0.8) < 1e-9,
      "selected tool starts on the live powered-up flange and the other at its CAD dock");
    // Exercise the physical session without running the still-unimplemented changeTool step.
    for (tick in 1...101) space.session.step(Int64.ofInt(tick * 10000000));
    for (i in 0...2) {
      final pose = simulation.linkPose(i + 1, 0);
      final before = i == 0 ? mounted : parked;
      for (axis in 0...3) {
        check(Math.abs(pose.position[axis] - before.position[axis]) < 1e-5,
          "automatic initial native mount holds the articulated tool under gravity");
      }
    }
    final arm = world.robot(application.simulatedIds[0]);
    if (arm == null) throw "Automatic startup did not publish its arm";
    final mission = MissionSessionProvider.player(application);
    if (mission == null) throw "Automatic startup did not register its mission";
    final home = mission.homing;
    if (home == null) throw "Powered-up fixture has no configured homing sequence";
    home.home();
    for (_ in 0...6000) {
      if (home.homingStatus() != "Complete") {
        space.session.step();
        home.update(application.timestep);
      }
    }
    check(home.homingStatus() == "Complete",
      'mounted tools permit the normal arm homing sequence ($backend: ${home.homingStatus()}, q=${arm.snapshot().positions.toArray()})');
    final beforeMove = simulation.linkPose(1, 0);
    arm.submit(materia.robot.core.RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, 0.25)], null));
    for (_ in 0...200) space.session.step();
    final moved = simulation.linkPose(1, 0);
    final stillParked = simulation.linkPose(2, 0);
    check(Math.abs(moved.position[0] - beforeMove.position[0] - 0.25) < 1e-4
      && Math.abs(stillParked.position[0] - parked.position[0]) < 1e-5,
      "normal startup mounts follow the moving arm while the other tool remains at its independent dock");
    final entry = manager.tools[0];
    final mountedJoint = entry.mount;
    if (mountedJoint == null) throw "Measured mounted tool lost its native joint";
    space.session.stop();
    simulation.destroyRobotJoint(mountedJoint);
    entry.mount = null;
    space.session.step();
    final empty = feedback.lock.observation();
    check(!empty.locked && empty.toolId == null,
      "destroying the physical master joint reports empty even with lock output on and initialToolId unchanged");
    space.session.stop();
    final unknown = simulation.createRobotFixedFollower(0, 1, entry.robotIndex, 0);
    space.session.step();
    var rejected = false;
    try feedback.lock.observation() catch (error:Exception)
      rejected = '$error'.contains("uncommissioned physical attachment");
    final missingInput = feedback.input("locked");
    check(rejected && missingInput != null && missingInput.value == null,
      "an unknown real attachment refuses identity with a named fault and unavailable input");
    space.session.stop();
    simulation.destroyRobotJoint(unknown);
    check(application.reset(), "changer session resets through the normal application lifecycle");
    final resetFeedback = feedback.lock.observation();
    check(resetFeedback.locked && resetFeedback.toolId == "a" && resetFeedback.sourceClockId != empty.sourceClockId
      && resetFeedback.sourceTimestampNs == Int64.ofInt(0),
      "reset recommissions the physical inputs in a new clock epoch without reusing old frames");
    final resetArm = simulation.linkPose(0, 1);
    final resetTool = simulation.linkPose(1, 0);
    check(Math.abs(resetTool.position[0] - resetArm.position[0] - 0.5) < 1e-6,
      "reset aligns the initial tool with the reset flange before the first physics tick");
    space.session.step();
    final heldAfterReset = simulation.linkPose(1, 0);
    check(Math.abs(heldAfterReset.position[0] - resetTool.position[0]) < 1e-5,
      "reset does not leave a tool pose for its follower to snap back on the next tick");
  }
}
