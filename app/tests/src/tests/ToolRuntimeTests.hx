package tests;

import app.AssemblyRobot;
import app.GeneratedAssemblyScene;
import app.ProjectDocumentSession;
import cadkit.modeling.AssemblyModel;
import cadbridge.AssemblyToolPartition;
import materia.assembly.AssemblyFrames;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;

/** Physical runtime ownership before the mission exchange state machine is enabled. */
class ToolRuntimeTests {
  static function check(ok:Bool, message:String):Void { if (!ok) throw message; }

  public static function main():Int {
    for (backend in [SimulationSpace.DETERMINISTIC, SimulationSpace.MUJOCO]) run(backend);
    Sys.println("Independent CAD tool runtimes passed on both backends");
    return 0;
  }

  static function run(backend:Int):Void {
    var cad = new AssemblyModel("m");
    var ids = ["arm", "head-a", "axis-a", "head-b", "axis-b"];
    for (id in ids) {
      cad.add(id);
      cad.connector(id, "mount", AssemblyFrames.identity());
      cad.connector(id, "tcp", AssemblyFrames.identity());
    }
    cad.connector("arm", "flange", AssemblyFrames.translation(0.5, 0, 0));
    cad.connector("arm", "dock-a", AssemblyFrames.translation(-0.4, 0, 0));
    cad.connector("arm", "dock-b", AssemblyFrames.translation(-0.8, 0, 0));
    cad.mate("mount-a", "fixed", "arm", "flange", "head-a", "mount");
    cad.mate("mount-b", "fixed", "arm", "dock-b", "head-b", "mount");
    for (suffix in ["a", "b"])
      cad.mateOnAxis("joint-" + suffix, "revolute", "head-" + suffix, "mount",
        "axis-" + suffix, "mount", {x:0, y:0, z:1}, 0,
        {lower:-1, upper:1, velocity:2, effort:5});
    var definition = cad.definition("independent-tools");
    var saved = new cadkit.modeling.AssemblyState(definition);
    saved.setJoint("joint-a", 0.1);
    var centers = new Map<String, Array<Float>>();
    for (id in ids) centers.set(id, [0.0, 0.0, 0.0]);
    var generated:GeneratedAssemblyScene = {
      objects:[for (id in ids) {id:"project:" + id, label:id, type:"rectangle",
        x:0.0, y:0.0, z:0.0, width:0.1, height:0.1, depth:0.1,
        collisionEnabled:false, dynamicBody:false, mass:1.0, red:0.5, green:0.5, blue:0.5, visible:true}],
      geometryBySnapshot:new Map(), assemblyDefinition:definition, assemblyState:saved.record(),
      localCentersByDefinition:centers, metresPerUnit:1.0, recipeDocument:null,
      physical:{metresPerUnit:1.0, parts:[for (id in ids) {id:id, materialId:"machined-steel",
        volume:0.001, density:1000.0, centerOfMass:[0.0, 0.0, 0.0],
        inertia:[1e-6, 0.0, 0.0, 0.0, 1e-6, 0.0, 0.0, 0.0, 1e-6]}]},
      robotTools:[for (suffix in ["a", "b"]) {kind:"suction", members:["head-" + suffix, "axis-" + suffix],
        contact:{occurrence:"head-" + suffix, connector:"tcp"},
        channel:"vacuum-" + suffix, sensor:"pressure-" + suffix}],
      missions:[{steps:[{kind:"changeTool", targetToolId:"b"}], toolChanger:{
        master:{occurrence:"arm", connector:"flange"}, lockOutput:"lock", lockedInput:"locked",
        identityInputs:["identity-0", "identity-1"], initialToolId:"a", maximumObservationAgeSeconds:0.1,
        tools:[for (i in 0...2) {id:i == 0 ? "a" : "b", channel:"vacuum-" + (i == 0 ? "a" : "b"),
          occurrence:i == 0 ? "head-a" : "head-b", connector:"mount", identityCode:i + 1,
          dock:{occurrence:"arm", connector:i == 0 ? "dock-a" : "dock-b"}}]
      }}]
    };
    var document = new ProjectDocumentSession(null, false);
    var harness = new SimulationHarness(0.001, 4, backend);
    try {
      document.openGeneratedProject(generated, null);
      var legacyHarness = new SimulationHarness(0.001, 4, backend);
      try {
        var legacy = AssemblyRobot.add(legacyHarness.simulation, document.scene, document,
          definition, backend == SimulationSpace.MUJOCO, 1, 0);
        var mass = 0.0;
        for (link in legacy.model.links) mass += link.mass;
        check(!legacy.model.floatingBase && legacy.parts.length == ids.length &&
          legacy.model.joints.length == 2 && Math.abs(mass - 5.001) < 1e-9,
          "ordinary assembly startup retains its complete CAD bodies and fixed anchor");
        legacy.runtime.submitPosition(0, 0.2, 1);
        for (tick in 1...1001) legacyHarness.step(haxe.Int64.ofInt(tick * 1000000));
        check(legacy.runtime.snapshot().faultCode == 0,
          "ordinary assembly startup still supports its original joint actuation");
        legacyHarness.dispose();
      } catch (error:Dynamic) { legacyHarness.dispose(); throw error; }
      var split = AssemblyToolPartition.split(definition, ["head-a", "head-b"], saved.record());
      var arm = AssemblyRobot.add(harness.simulation, document.scene, document, split.armDefinition,
        backend == SimulationSpace.MUJOCO, 1, 0, null, false, null, null, false, null, split.armState);
      var tools:Array<AssemblyRobot> = [];
      for (i in 0...split.tools.length) {
        var source = split.tools[i];
        tools.push(AssemblyRobot.add(harness.simulation, document.scene, document, source.definition,
          backend == SimulationSpace.MUJOCO, 1, i + 1, null, false, null, null, false, source));
      }
      check(arm.parts.length == 1 && tools[0].parts.length == 2 && tools[1].parts.length == 2,
        "each CAD body belongs to exactly one physical runtime");
      for (i in 0...2) {
        var suffix = i == 0 ? "a" : "b", other = i == 0 ? "b" : "a";
        check(tools[i].model.floatingBase && tools[i].model.joints.length == 1 &&
          tools[i].model.joints[0].id == "joint-" + suffix, "tool owns only its internal joint");
        check(tools[i].blueprint.sensorById("pressure-" + suffix) != null &&
          tools[i].blueprint.sensorById("pressure-" + other) == null,
          "tool feedback binds to its own runtime");
        check([for (c in tools[i].blueprint.channels) if (c.id == "vacuum-" + suffix) c].length == 1 &&
          [for (c in tools[i].blueprint.channels) if (c.id == "vacuum-" + other) c].length == 0,
          "process outputs belong only to their physical tool runtime");
      }
      harness.simulation.createRobotFixedFollower(0, 0, 1, 0);
      var parked = harness.simulation.linkPose(2, 0);
      var dock = harness.spawnBox(parked.position, [0.01, 0.01, 0.01]);
      harness.simulation.createRobotBodyFixedFollower(dock, 2, 0);
      tools[0].runtime.submitPosition(0, 0.2, 1);
      for (tick in 1...2001) harness.step(haxe.Int64.ofInt(tick * 1000000));
      var observed = tools[0].runtime.snapshot();
      check(observed.faultCode == 0 && Math.abs(observed.q.get(0) - 0.2) < 0.02,
        "a mounted tool's own runtime actuates its CAD joint");
      var still = harness.simulation.linkPose(2, 0);
      for (axis in 0...3) check(Math.abs(still.position[axis] - parked.position[axis]) < 1e-5,
        "the other floating tool stays physically parked at its dock");
      harness.dispose();
      document.dispose();
    } catch (error:Dynamic) { harness.dispose(); document.dispose(); throw error; }
  }
}
