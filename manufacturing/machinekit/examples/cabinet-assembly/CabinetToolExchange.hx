import cadbridge.AssemblySimulationBridge;
import cadbridge.CellCollisionSnapshot;
import cadkit.modeling.AssemblyState;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import robotkit.planning.KinematicCell;
import robotkit.tool.SimulatedChangerLock;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

typedef CabinetExchangePart = {
  var id:String;
  var hulls:Array<Array<Float>>;
  var pose:Transform3;
  @:optional var capsules:Array<CabinetCollisionProxies.CabinetProxyPrimitive>;
  @:optional var refine:() -> Array<Array<Float>>;
};
typedef CabinetExchangeTool = {
  root:String, parts:Array<CabinetExchangePart>, rootTtcp:Transform3,
  definition:Null<materia.assembly.AssemblyDefinition>,
  rest:Null<materia.assembly.AssemblyDefinition.AssemblyStateRecord>
};
typedef CabinetExchangeAssets = {
  scene:SceneArtifact.SceneArtifactData, physical:AssemblyPhysicalData,
  main:Array<CabinetExchangePart>, driver:Array<String>, tools:Map<String, CabinetExchangeTool>,
  available:Array<String>, design:machinekit.robotics.EndEffectorSet
};

/** Actual CAD tool bodies and full-arm joint certificates in one planning
 * scene. Source CAD mates describe design; this owner's attachments describe
 * which tool is on the robot or in its dock at each instant.
 */
class CabinetToolExchange implements std.Disposable {
  public final assets:CabinetExchangeAssets;
  public final planner:CabinetPathPlanner;
  public final cell:KinematicCell;
  public final runtime:cadbridge.EndEffectorRuntimeBridge.EndEffectorChangerRuntimeBundle;
  public private(set) var active:Null<String> = "gripper";
  final lock:SimulatedChangerLock;
  final driverRoot = "arm/tool/tool/half";
  final gripperRoot = "gripper/half";
  final master = "arm/tool/robot/master";
  final flange = "arm/toolFlange";
  final moving:Array<String> = [];
  final groups:Map<String, Array<CabinetExchangePart>> = [];
  final roots:Map<String, String> = [];
  final known:Map<String, Bool> = [];
  final processParts:Array<CabinetExchangePart> = [];
  final screws:Array<String> = [];
  final docks:Map<String, Transform3> = [];
  final collar:Array<Array<Float>>;
  final flangeTcoupling:Transform3;
  final halfMate:Transform3;
  var docking:Null<String>;
  var pickupContact:Null<materia.project.SceneScrewDefinition.SceneScrew>;
  var threadContact:Null<materia.project.SceneScrewDefinition.SceneScrew>;
  var payload:Null<String>;
  var gripContact:Null<String>;
  var closedOn:Null<String>;
  var lifterContact:Null<String>;
  final toolStates:Map<String, AssemblyState> = [];
  final toolSweep:Map<String, Array<Array<Float>>> = [];

  public static function prepare(?preparedScene:SceneArtifact.SceneArtifactData,
      ?available:Array<String>):CabinetExchangeAssets {
    var scene = preparedScene ?? CabinetScrewdrivingCell.scene(false, true, null, false, true);
    var selected = available?.copy() ?? ["gripper", "driver"];
    if (!selected.contains("gripper")
      || !selected.contains("driver")) {
      throw "Cabinet ownership needs its initial gripper and driver";
    }
    var physical = CabinetPathPlanner.physicalData(scene), tools:Map<String, CabinetExchangeTool> = [];
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Cabinet tool exchange needs its actual CAD definition";
    var toolRoot = "arm/tool/tool/half", state = new AssemblyState(definition, scene.assemblyState);
    var detached = AssemblySimulationBridge.subtree(definition, toolRoot, scene.assemblyState);
    var main = parts(scene, physical, "");
    var routing = new CabinetHarnessPlan(new CabinetProduct());
    for (c in routing.product.connections) {
      for (i in 0...main.length) {
        if (main[i].id == "work/" + c.harness) {
          var part = main[i];
          main[i] = {
            id: part.id,
            hulls: part.hulls,
            pose: part.pose,
            capsules: routing.capsules(c.id),
            refine: part.refine
          };
        }
      }
    }
    var robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length == 0) throw "Cabinet tool exchange needs its robot tool";
    var at = robotTools[0].contact;
    tools.set("driver", {
      root: toolRoot,
      parts: [for (part in main) if (detached.occurrences.contains(part.id)) part],
      rootTtcp: metric(state.worldPose(toolRoot)).inverse()
        .compose(metric(state.worldConnector(at.occurrence, at.connector))),
      definition: null,
      rest: null
    });
    for (id in selected) {
      if (id != "driver") {
        var gripper = CabinetToolSet.tool(new machinekit.robotics.RobotFlange(50), id);
        var tooling = new machinekit.assembly.MachineAssembly();
        tooling.include(id, gripper);
        if (id != "lifter") {
          tooling.addComponent("air", new machinekit.pneumatic.AirSupply(CabinetPlacementCell.GRIPPER_PRESSURE_PA),
            AssemblyFrames.translation(1000, 0, 0));
          var inlet = gripper.port("air1");
          tooling.connectPorts("gripper-air", "air", "air", id + "/" + inlet.instanceId, inlet.portName);
        }
        for (name in gripper.portNames()) {
          if (id == "lifter" || name != "air1") {
            var port = gripper.port(name);
            tooling.exposePort(name, id + "/" + port.instanceId, port.portName);
          }
        }
        var gripScene = machinekit.assembly.AssemblyPreview.scene(tooling, "cabinet-parked-" + id, 0, null, false);
        var gripPhysical = CabinetPathPlanner.physicalData(gripScene);
        tools.set(id, {
          root: id + "/half",
          parts: [for (part in parts(gripScene, gripPhysical, "")) if ((part.id).startsWith(id + "/")) part],
          rootTtcp: metric(gripper.memberConnectorFrame("half",
            "master")).compose(metric(gripper.mountTFrame("contact").raw())),
          definition: gripScene.assemblyDefinition,
          rest: gripScene.assemblyState
        });
      }
    }
    return {
      scene: scene,
      physical: physical,
      main: main,
      driver: detached.occurrences,
      tools: tools,
      available: selected,
      design: CabinetToolSet.reference(new machinekit.robotics.RobotFlange(50), selected)
    };
  }
  static function parts(scene:SceneArtifact.SceneArtifactData, physical:AssemblyPhysicalData,
      prefix:String):Array<CabinetExchangePart> {
    var assemblyDef = scene.assemblyDefinition;
    if (assemblyDef == null) throw "Cabinet tool exchange needs its actual CAD definition";
    var flat = AssemblyDefinitionFlattener.flatten(assemblyDef),
      state = new AssemblyState(assemblyDef, scene.assemblyState);
    return [for (o in flat.occurrences) {
      var definition = [for (d in flat.definitions) if (d.id == o.definition) d][0];
      var data = [for (p in physical.parts) if (p.id == o.definition) p][0];
      var hulls = [for (piece in materia.assembly.AssemblyPhysical.collisionPieces(o.id, definition, data))
        [for (v in piece) v * scene.metresPerUnit]];
      var mesh = [for (part in scene.parts) if (part.id == o.definition) part][0];
      var exact:Null<Array<Array<Float>>> = definition.collisionHulls == null ? null : hulls;
      {id: prefix + o.id, pose: metric(state.worldPose(o.id)), hulls: hulls, refine: () -> {
        var cached = exact;
        if (cached == null) {
          cached = [[for (v in spatialkit.ConvexHullVertices.safeFromMesh(mesh.vertices, mesh.vertexCount,
            0.0005 / scene.metresPerUnit).vertices) v * scene.metresPerUnit]];
          exact = cached;
        }
        return cached;
      }
      };
    }];
  }
  public function new(assets:CabinetExchangeAssets, ?observedController:Transform3, ?movable:Array<String>) {
    this.assets = assets;
    planner = new CabinetPathPlanner(assets.scene, assets.physical);
    for (part in assets.main) known.set(part.id, true);
    for (id in assets.available) {
      var tool = assets.tools.get(id);
      if (tool == null) throw "Unknown executed tool identity";
      roots.set(id, tool.root);
      groups.set(id, tool.parts);
      var toolDef = tool.definition;
      if (toolDef != null) toolStates.set(id, new AssemblyState(toolDef, tool.rest));
    }
    var missions = assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Cabinet tool exchange needs its authored fastening mission";
    for (step in missions[0].steps) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
      if (job != null) screws.push(job.screw);
    }
    var state = planner.state;
    var nominal = metric(state.worldPose("work/controller"));
    var observed = observedController ?? nominal;
    if (observed.translation().sub(nominal.translation()).norm() > 0.0005
      || observed.rotation().angularDistance(nominal.rotation()) > 0.02) {
      throw "Controller seating observation is outside the retained placement gate tolerances";
    }
    var coupling = metric(state.worldConnector(master, "tool"));
    flangeTcoupling = metric(state.worldConnector(flange, "face")).inverse().compose(coupling);
    halfMate =
      metric(state.worldPose(driverRoot)).inverse().compose(metric(state.worldConnector(driverRoot, "master")));
    var contact = metric(state.worldConnector("work/controller", "grasp"));
    contact = Transform3.from(contact.translation(), new Quat(1, 0, 0, 0));
    var gripperTool = assets.tools.get("gripper");
    if (gripperTool == null) throw "Unknown executed tool identity";
    var desired = contact.compose(gripperTool.rootTtcp.inverse()).compose(halfMate).compose(flangeTcoupling.inverse());
    var robot = new CabinetPlanningRobot(assets.scene);
    if (!robot.solveFlange(source(desired))) throw "Seated-placement gripper pose is outside actual arm reach";
    var initial = robot.coordinates();
    for (i in 0...6) state.setJoint('arm/j${i+1}', initial[i]);
    state.forwardKinematics();
    // Keep the parked gripper clear of the final row of screw presenters.
    docks.set("gripper", Transform3.from(new Vec3(0.55, 0.05, 0.5), new Quat(1, 0, 0, 0)));
    docks.set("driver", Transform3.from(new Vec3(0.3, 0.15, 0.55), new Quat(1, 0, 0, 0)));
    docks.set("terminals", Transform3.from(new Vec3(-0.55, 0.15, 0.6), new Quat(1, 0, 0, 0)));
    docks.set("lifter", Transform3.from(new Vec3(0.05, 0.45, 0.6), new Quat(1, 0, 0, 0)));
    var dock = new CabinetToolDock(), facet = machinekit.component.CollisionHullFacet.of(dock);
    if (facet == null) throw "Dock lost its authored CAD solids";
    collar = [for (piece in facet.hulls) [for (v in piece) v * 0.001]];
    cell = new KinematicCell(new NativeCollisionWorld(), 0.001);
    lock = new SimulatedChangerLock("gripper", "cabinet-exchange");
    runtime = cadbridge.EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(assets.design, "contact", "gripper",
      Int64.fromFloat(cell.timeSeconds * 1e9), Int64.ofInt(100000000), null, lock);
    try {
      for (part in assets.main) {
        var driver = assets.driver.contains(part.id);
        var pose = driver ? part.pose : metric(state.worldPose(part.id));
        var arm = (part.id).startsWith("arm/") && !driver;
        cell.add(part.id, part.id == "work/controller" ? observed : pose,
          part.capsules == null ? [CabinetCollisionProxies.box(part.hulls)] : null,
          !arm && !driver && !screws.contains(part.id) && (movable == null || !movable.contains(part.id)),
          part.capsules == null ? null : [for (cap in part.capsules) {pose: cap.pose, geometry: cap.geometry}]);
        if (arm) moving.push(part.id);
      }
      for (id in assets.available) {
        if (id != "driver") {
          for (part in groupOf(id)) {
            cell.add(part.id, part.pose,
              [CabinetCollisionProxies.box(part.hulls)]);
          }
        }
      }
      for (id in assets.available) {
        var root = rootOf(id), origin = cell.pose(root);
        for (part in groupOf(id)) {
          if (part.id != root) {
            cell.attach(part.id, root, Transform3.identity(), origin.inverse().compose(cell.pose(part.id)), 0.0002,
              0.001);
          }
        }
        cell.add("dock/" + id, dockOf(id), collar, true);
      }
      for (id in assets.available) {
        if (id != "gripper") {
          var root = rootOf(id);
          cell.observe(root, dockOf(id));
          cell.attach(root, "dock/" + id, halfMate, halfMate, 0.0002, 0.001);
        }
      }
      var masterMate = metricConnector(master, "tool");
      cell.observe(gripperRoot, cell.pose(master).compose(masterMate).compose(halfMate.inverse()));
      cell.attach(gripperRoot, master, halfMate, masterMate, 0.0002, 0.001);
      planner.observeScene(observations, policy, synchronize, exactGeometry);
    } catch (error:Exception) {
      cell.dispose();
      throw error;
    }
  }
  function toolData(id:String):CabinetExchangeTool {
    var value = assets.tools.get(id);
    if (value == null) throw "Unknown executed tool identity";
    return value;
  }
  function groupOf(id:String):Array<CabinetExchangePart> {
    var value = groups.get(id);
    if (value == null) throw "Unknown executed tool group";
    return value;
  }
  function rootOf(id:String):String {
    var value = roots.get(id);
    if (value == null) throw "Unknown executed tool root";
    return value;
  }
  function dockOf(id:String):Transform3 {
    var value = docks.get(id);
    if (value == null) throw "Unknown executed tool dock";
    return value;
  }
  public function metricConnector(member:String, name:String):Transform3 {
    for (id in assets.available) {
      var state = toolStates.get(id);
      if (state != null && [for (part in groupOf(id)) if (part.id == member) part].length == 1)
        return metric(state.worldPose(member)).inverse().compose(metric(state.worldConnector(member, name)));
    }
    return metric(planner.state.worldPose(member)).inverse()
      .compose(metric(planner.state.worldConnector(member, name)));
  }
  function now():Int64 return Int64.fromFloat(cell.timeSeconds * 1e9);
  function synchronize(dt:Float):Void {
    cell.observeAll([for (id in moving) {id: id, pose: metric(planner.state.worldPose(id))}]);
    if (dt > 0) cell.wait(dt);
  }
  function exactGeometry(member:String):Null<Array<Array<Float>>> {
    // Arm source hulls already use the mechanism's link-local offsets.
    if ((member).startsWith("arm/") && !assets.driver.contains(member)) return null;
    if ((member).startsWith("dock/")) return collar;
    for (part in assets.main.concat(processParts)) {
      if (part.id == member) {
        return part.refine == null
          ? part.hulls : part.refine();
      }
    }
    for (id in assets.available) {
      for (part in groupOf(id)) {
        if (part.id == member) {
          var swept = toolSweep.get(member);
          return swept ?? (part.refine == null ? part.hulls : part.refine());
        }
      }
    }
    return null;
  }
  function observations(base:CellCollisionSnapshot, _q:Array<Float>):CellCollisionSnapshot {
    // Accepted screws follow their live support/plate attachment, including
    // during panel carrying. Loose screws retain the shared driver's observer.
    var retained = [for (id in screws) if (cell.parent(id) != null) id];
    var hulls =
      [for (hull in base.hulls) if (!assets.driver.contains(hull.member) && !retained.contains(hull.member)
      && ((hull.member).startsWith("arm/") || screws.contains(hull.member) || !known.exists(hull.member))) hull];
    var carrier = planner.carrierLink(flange), world = planner.carrierPose(flange, planner.coordinates());
    for (part in assets.main.concat(processParts)) {
      if (!(part.id).startsWith("arm/")
        && (!screws.contains(part.id) || retained.contains(part.id))) {
        var held = carriedMember(part.id), pose = cell.pose(part.id);
        var owner = held ? robotkit.collision.CollisionSceneBuilder.CollisionOwner.Held("cabinet-planning",
          carrier) : robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture;
        var local = held ? world.inverse().compose(pose) : pose;
        var capsules = part.capsules;
        if (capsules != null) {
          for (i in 0...capsules.length) {
            var cap = capsules[i];
            hulls.push(CellCollisionSnapshot.observation(part.id + "/capsule/" + i, owner,
              cap.bounds, local.compose(cap.pose), false, part.id, cap.geometry));
          }
        } else {
          for (i in 0...part.hulls.length) {
            hulls.push(CellCollisionSnapshot.observation(part.id + "/observed/" + i,
              owner, part.hulls[i], local, false, part.id));
          }
        }
      }
    }
    for (id in assets.available) {
      for (part in groupOf(id)) {
        var attached = active == id, pose = cell.pose(part.id);
        var swept = toolSweep.get(part.id);
        var solids = swept ?? part.hulls;
        for (i in 0...solids.length) {
          hulls.push(CellCollisionSnapshot.observation(part.id + "/exchange/" + i,
            attached ? robotkit.collision.CollisionSceneBuilder.CollisionOwner.Mechanism("cabinet-planning",
            carrier) : robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
            solids[i], attached ? world.inverse().compose(pose) : pose, attached, part.id));
        }
      }
    }
    for (id in assets.available) {
      for (i in 0...collar.length) {
        hulls.push(CellCollisionSnapshot.observation('dock/$id/$i',
          robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
          collar[i], dockOf(id), false, "dock/" + id));
      }
    }
    var result = new CellCollisionSnapshot(base.controller, base.root, [], hulls);
    for (part in base.parts) {
      if (screws.contains(part.member)
        && !retained.contains(part.member)) {
        result.part(part);
      }
    }
    return result;
  }
  function carriedMember(member:String):Bool {
    var parent = cell.parent(member);
    while (parent != null) {
      if (parent == master) return true;
      parent = cell.parent(parent);
    }
    return false;
  }
  function within(member:String, ancestor:String):Bool {
    var at:Null<String> = member;
    while (at != null) {
      if (at == ancestor) return true;
      at = cell.parent(at);
    }
    return false;
  }
  function policy(scene:robotkit.collision.CollisionSceneBuilder):Void {
    var interfaces = new collisionkit.UniformContactPolicy(scene.description);
    if (pickupContact != null) {
      var pickup:materia.project.SceneScrewDefinition.SceneScrew = pickupContact;
      var presenter = pickup.presenter;
      if (presenter != null) {
        for (a in scene.contacts([pickup.screw])) {
          for (b in scene.contacts([presenter]))
            scene.pair(a, b, CollisionPairRule.Allow, CollisionPairStatus.ProcessContact, 0, 0);
        }
      }
    }
    if (threadContact != null) {
      var thread:materia.project.SceneScrewDefinition.SceneScrew = threadContact;
      // The head/mating face has a bounded CAD seating tolerance. Its shank
      // remains checked against the exact through-bore throughout the process.
      for (a in scene.memberObjects([thread.screw])) {
        var head = switch scene.description.objects[a].geometry {
          case Convex(points):
            var above = true;
            for (i in 0...(points.length / 3).toInt()) {
              if (points[i * 3 + 2] < -1e-9) above = false;
            }
            above;
          case _: false;
        };
        if (head) {
          for (b in scene.contacts([thread.clamped])) {
            scene.pair(scene.description.objects[a].name, b, CollisionPairRule.Allow,
              CollisionPairStatus.ProcessContact,
              0, 0);
          }
        }
      }
      for (a in scene.contacts([driverCapacity().bitMember])) {
        for (b in scene.contacts([thread.clamped, thread.frame]))
          scene.pair(a, b, CollisionPairRule.Touch, CollisionPairStatus.ProcessContact, 0, 0);
      }
      // The module stack also ends at the backplate bore/mating face. Check
      // actual material there at contact clearance, rather than inflating the
      // designed bore/short screw-tip gap by the free-space margin.
      var backing = thread.clamped == "work/backplate" ? "work/enclosure" : thread.clamped == "work/cover"
        ? null : "work/backplate";
      if (backing != null) {
        for (a in scene.contacts([thread.screw])) {
          for (b in scene.contacts([backing]))
            scene.pair(a, b, CollisionPairRule.Touch, CollisionPairStatus.ProcessContact, 0, 0);
        }
      }
      for (a in scene.contacts([thread.screw])) {
        for (b in scene.contacts([thread.frame]))
          scene.pair(a, b, CollisionPairRule.Allow, CollisionPairStatus.ProcessContact, 0);
      }
    }
    var activeLifter = lifterContact;
    if (activeLifter != null && active == "lifter") {
      // After measured capture these interfaces are fixed in the carried
      // assembly. Before pickup and after seating they remain Touch checks.
      for (i in 0...4) {
        interfaces.pair('lifter/payload/cup$i', activeLifter,
          payload == activeLifter ? CollisionPairRule.Allow : CollisionPairRule.Touch,
          CollisionPairStatus.ProcessContact);
      }
    }
    var activeGrip = gripContact, mounted = active;
    if (activeGrip != null && mounted != null) {
      // The declared compliant pad/module interface is checked by grasp-frame
      // capture and jaw travel. Other tool parts and all external objects remain checked.
      var fingers = [for (part in groupOf(mounted)) if (part.id.contains("/finger")) part.id];
      for (a in scene.contacts(fingers)) {
        for (b in scene.contacts([activeGrip]))
          scene.pair(a, b, CollisionPairRule.Allow, CollisionPairStatus.ProcessContact, 0);
      }
    }
    var carried = payload;
    if (carried != null) {
      // A completed panel and its measured, fixed attachment subtree are one
      // rigid payload. Preserve all its external arm/environment checks; the
      // source placement/fastening owners qualified its internal interfaces.
      if (carried == "work/backplate" || carried == "work/cover") {
        var members = [for (part in assets.main.concat(processParts)) if (within(part.id, carried)) part.id];
        var bodies:Array<Int> = [];
        for (name in scene.contacts(members)) {
          var body = scene.description.objects[scene.object(name)].body;
          if (!bodies.contains(body)) bodies.push(body);
        }
        for (i in 0...bodies.length) {
          for (j in i + 1...bodies.length)
            scene.description.setBodyRule(bodies[i], bodies[j], CollisionPairRule.Allow, CollisionPairStatus.Rigid);
        }
      }
      var module = carried.removePrefix("work/");
      var rests = carried == "work/backplate" ? [
        "fixture",
        "work/plate-support1",
        "work/plate-support2",
        "work/plate-support3",
        "work/plate-support4"
      ] : carried == "work/cover" ? [
        "work/enclosure",
        "work/cover-boss1",
        "work/cover-boss2",
        "work/cover-boss3",
        "work/cover-boss4"
      ] : [
        'work/$module-support1',
        'work/$module-support2'
      ];
      for (part in assets.main) {
        if ((part.id).startsWith('kit/$module/')) rests.push(part.id);
      }
      if (carried == "work/backplate" || carried == "work/cover") {
        for (rest in rests) {
          interfaces.pair(carried, rest, CollisionPairRule.Touch,
            CollisionPairStatus.DeclaredContact);
        }
      } else {
        for (a in scene.contacts([carried])) {
          for (b in scene.contacts(rests))
            scene.pair(a, b, CollisionPairRule.Touch, CollisionPairStatus.DeclaredContact, 0);
        }
      }
    }
    for (id in assets.available) {
      // Internal coordinates are held for air/dock motion: the mounted tool
      // is one rigid compound. Its named parts still collide with everything
      // outside that compound. Contact/process owners qualify configuration changes.
      if (active == id) {
        var contacts = scene.contacts([for (part in groupOf(id)) part.id]);
        for (i in 0...contacts.length) {
          for (j in i + 1...contacts.length)
            scene.pair(contacts[i], contacts[j], CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact, 0);
        }
      }
      for (a in scene.contacts([rootOf(id)])) {
        for (b in scene.contacts(["dock/" + id]))
          scene.pair(a, b, CollisionPairRule.Touch, CollisionPairStatus.DeclaredContact, 0);
      }
      if (active == id || docking == id) {
        for (a in scene.contacts([rootOf(id)])) {
          for (b in scene.contacts([master]))
            scene.pair(a, b, CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact, 0);
        }
      }
    }
  }
  function moveCoupling(target:Transform3):Void {
    function prepare(from:Array<Float>, goal:Transform3):Array<Array<Float>> {
      if (!planner.certify(from, from)) throw 'Dock start blocked: ${planner.failure}';
      var flangeGoal = goal.compose(halfMate).compose(flangeTcoupling.inverse());
      var path = planner.flangeRoute(flangeGoal);
      if (path.length > 2) {
        println('Free-space detour with ${path.length-1} checked joint edges (tool=$active).');
        _ = std.io.Stdio.stdout().flush();
      }
      return path.slice(1);
    }
    var waypoints:Array<Array<Float>>;
    try waypoints = planner.withCollisionChecks(() -> prepare(planner.coordinates(), target)) catch (error:Exception)
      throw 'Dock path (active=$active, docking=$docking, target=${target.translation().toArray()}): $error';
    for (waypoint in waypoints) {
      var motion = planner.edgeMotion(waypoint, [for (_ in 0...6) 1.0], () -> null, [for (_ in 0...6) 0.5]);
      for (_ in 0...100000) {
        if (motion.completed() || motion.failure() != null) break;
        motion.finishEdge();
      }
      if (!motion.completed()) throw 'Dock joint playback failed: ${motion.failure()}';
    }
  }
  public function run():Void select("driver");
  public function select(incoming:String):Void {
    if (!groups.exists(incoming) || payload != null || closedOn != null || lifterContact != null
      || [for (id in screws) if (carriedMember(id)) id].length > 0) {
      throw "Tool exchange needs an available tool and no carried/contacting part";
    }
    if (active == incoming) return;
    planner.withCollisionChecks(() -> {
      exchangeTo(incoming);
      return true;
    });
  }
  function exchangeTo(incoming:String):Void {
    var outgoing = active;
    if (outgoing == null) throw "Tool exchange cannot resume an incomplete transfer";
    var root = rootOf(outgoing), initial = cell.pose(root);
    moveCoupling(Transform3.from(initial.translation().add(new Vec3(0, 0, 0.08)), initial.rotation()));
    var dock = dockOf(outgoing);
    moveCoupling(dock.compose(Transform3.from(new Vec3(0, -0.1, 0), Quat.identity())));
    moveCoupling(dock);
    lock.lock(now());
    runtime.transaction.begin(incoming, now(), "cabinet-exchange");
    runtime.transaction.confirmUnlocked(now());
    cell.attach(root, "dock/" + outgoing, halfMate, halfMate, 0.0002, 0.001);
    lock.detachTool(now());
    runtime.transaction.confirmDetached(now());
    active = null;
    docking = outgoing;
    planner.observationsChanged();
    moveCoupling(dock.compose(Transform3.from(new Vec3(0, 0, -0.05), Quat.identity())));
    docking = null;
    planner.observationsChanged();
    dock = dockOf(incoming);
    moveCoupling(dock.compose(Transform3.from(new Vec3(0, 0, -0.05), Quat.identity())));
    docking = incoming;
    planner.observationsChanged();
    moveCoupling(dock);
    cell.attach(rootOf(incoming), master, halfMate, metricConnector(master, "tool"), 0.0002, 0.001);
    lock.attachTool(incoming, now());
    runtime.transaction.confirmAttached(now());
    runtime.transaction.confirmLocked(now());
    active = incoming;
    docking = null;
    planner.observationsChanged();
    var departure = dock.compose(Transform3.from(new Vec3(0, -0.1, 0), Quat.identity()));
    moveCoupling(departure);
    moveCoupling(departure.compose(Transform3.from(new Vec3(0, 0, -0.05), Quat.identity())));
  }
  public function activeToolFrame():Transform3 {
    var current = active;
    if (current == null || cell.parent(rootOf(current)) != master) throw "Motion requires the actually mounted tool";
    return cell.pose(rootOf(current)).compose(toolData(current).rootTtcp);
  }
  /** Use the captured actual flange/TCP transform, preserving its mating residual. */
  public function moveTool(target:Transform3):Void {
    var flangeTtcp = metric(planner.state.worldConnector(flange, "face")).inverse().compose(activeToolFrame());
    moveCoupling(target.compose(flangeTtcp.inverse()).compose(flangeTcoupling).compose(halfMate.inverse()));
  }
  /** Qualify the entire linear jaw sweep using actual CAD FK, then commit that
   * accepted configuration and its clocked process duration. No grip forces are modeled.
   */
  public function gripWidth(width:Null<Float>, module:Null<String>):Void {
    var id = active;
    if (id == null || (id != "gripper" && id != "terminals")
      || !toolStates.exists(id)) {
      throw "Mounted tool is not a gripper";
    }
    var state = toolStates.get(id), spec = CabinetToolSet.gripperTool(id).spec;
    if (state == null) throw "Mounted gripper has no actual CAD joint state";
    var travel = width == null ? 0.0 : (spec.maximumPartWidth() - width) / 2;
    if (width != null) {
      var window = spec.grippedTravelWindow();
      if (!Math.isFinite(width) || travel < window.lower || travel > window.upper || module == null)
        throw "Grasp needs a supported width and actual module identity";
    }
    var joint = id + "/payload/gripper/jaw-left-slide", previous = state.joint(joint);
    state.setJoint(joint, travel);
    state.forwardKinematics();
    var root = rootOf(id), rootInverse = metric(state.worldPose(root)).inverse();
    var updates = [for (part in groupOf(id)) if (part.id != root) {
      var relative = rootInverse.compose(metric(state.worldPose(part.id)));
      {
        id: part.id, relative: relative, pose: cell.pose(root).compose(relative)
      };
    }];
    var previousContact = gripContact;
    gripContact = module;
    for (update in updates) {
      var current = cell.pose(update.id), delta = current.inverse().compose(update.pose);
      if (delta.translation().norm() < 1e-12 && delta.rotation().angularDistance(Quat.identity()) < 1e-10) continue;
      var part = [for (part in groupOf(id)) if (part.id == update.id) part][0];
      toolSweep.set(part.id,
        [for (hull in part.hulls) hull.concat(robotkit.collision.CollisionClearance.placed(hull, delta))]);
    }
    planner.observationsChanged();
    var clear = false;
    try clear = planner.certify(planner.coordinates(), planner.coordinates()) catch (error:Exception) {
      toolSweep.clear();
      state.setJoint(joint, previous);
      gripContact = previousContact;
      planner.observationsChanged();
      throw error;
    }
    toolSweep.clear();
    if (!clear) {
      state.setJoint(joint, previous);
      gripContact = previousContact;
      planner.observationsChanged();
      throw 'Jaw sweep refused: ${planner.failure}';
    }
    for (update in updates) {
      cell.detach(update.id);
      cell.observe(update.id, update.pose);
      cell.attach(update.id, root, Transform3.identity(), update.relative, 0.0002, 0.001);
    }
    closedOn = width == null ? null : module;
    planner.observationsChanged();
    planner.wait(Math.max(0.1, Math.abs(travel - previous) / spec.cylinderSpeed));
  }
  public function captureModule(module:String, grasp:Transform3):Void {
    if (payload != null || closedOn != module || active == null
      || active == "driver") {
      throw "Module capture needs an empty mounted gripper";
    }
    cell.attach(module, master, grasp, cell.pose(master).inverse().compose(activeToolFrame()), 0.00005, 0.0001);
    payload = module;
    gripContact = module;
    planner.observationsChanged();
  }
  public function seatModule(module:String, parent:String, mount:Transform3, target:Transform3):Void {
    if (payload != module) throw "Only the actually carried module can be seated";
    cell.attach(module, parent, mount, target, 0.0005, 0.02);
    payload = null;
    planner.observationsChanged();
  }
  public function clearGripContact():Void {
    gripContact = null;
    planner.observationsChanged();
  }
  public function setLifterContact(panel:Null<String>):Void {
    if (active != "lifter" || (panel != null && panel != "work/backplate" && panel != "work/cover"))
      throw "Lifter contact needs its mounted tool and a named panel";
    if (payload != null && panel != payload) throw "Cannot change contact identity while carrying a panel";
    if (panel != null) cell.pose(panel);
    lifterContact = panel;
    planner.observationsChanged();
  }
  public function capturePanel(panel:String, grasp:Transform3, fixtureReleased:Bool, vacuumReady:Bool):Void {
    if (active != "lifter" || lifterContact != panel || payload != null || !vacuumReady || (cell.parent(panel) != null
      && cell.parent(panel) != "fixture") || (cell.parent(panel) == "fixture" && !fixtureReleased)) {
      throw "Panel capture needs a sealed empty lifter and a released fixture/kit member";
    }
    cell.attach(panel, master, grasp, cell.pose(master).inverse().compose(activeToolFrame()), 0.00005, 0.0001);
    payload = panel;
    planner.observationsChanged();
  }
  public function seatPanel(panel:String, parent:String, mount:Transform3, target:Transform3):Void {
    if (active != "lifter" || payload != panel || lifterContact != panel) throw "Only the captured panel can be seated";
    cell.attach(panel, parent, mount, target, 0.0005, 0.02);
    payload = null;
    planner.observationsChanged();
  }
  public function carriesPanel(panel:String):Bool return active == "lifter" && payload == panel
    && cell.parent(panel) == master;
  public function hasPart(member:String):Bool return known.exists(member);
  public function requireSeatedModule(module:String):Void {
    if (!(module).startsWith("work/")) throw "Cabinet fastening needs a named work module";
    var id = module.removePrefix("work/"),
      parent = (id == "backplate" || id == "cover") ? "work/enclosure" : "work/backplate";
    var actual = cell.pose(module).compose(metricConnector(module, "mount"));
    var target = cell.pose(parent).compose(metricConnector(parent, id));
    var assemblyDef = assets.scene.assemblyDefinition;
    if (assemblyDef == null) throw "Cabinet tool exchange lost its assembly definition";
    var declared = [for (joint in AssemblyDefinitionFlattener.flatten(assemblyDef).joints)
      if (joint.child == module && joint.parent == parent) joint].length > 0;
    if ((cell.parent(module) != parent && !(declared && cell.parent(module) == null)) || actual.translation()
      .sub(target.translation()).norm() > 0.0005 || actual.rotation().angularDistance(target.rotation()) > 0.02) {
      throw 'Cabinet module $module is not seated';
    }
  }

  /** Return from the dock through certified approach segments to the actual
   * first presenter standoff. This is motion, not a reset to source coordinates.
   */
  public function approachFastening():Void {
    planner.withCollisionChecks(() -> {
      approachPresenter();
      return true;
    });
  }
  function approachPresenter():Void {
    if (active != "driver") throw "Fastening approach requires the picked driver";
    var start = [for (part in assets.main) if (part.id == driverRoot) part][0];
    // Keep the dock attitude until the full driver has cleared the collar.
    // Rotating as soon as the half clears sweeps its long body back into it.
    var front = dockOf("driver").compose(Transform3.from(new Vec3(0, -0.35, -0.05), Quat.identity()));
    moveCoupling(front);
    moveCoupling(Transform3.from(front.translation(), start.pose.rotation()));
    moveCoupling(start.pose);
  }
  /** Canonical executed pose, including the captured changer mating residual. */
  public function worldPose(member:String):Transform3 return cell.pose(member);
  /** Explicit additional kit inputs. Their live poses and attachment ownership
   * participate in every subsequent arm-path query, including after installation.
   */
  public function addProcessPart(part:CabinetExchangePart):Void {
    if (part == null || known.exists(part.id) || part.hulls == null || part.hulls.length == 0)
      throw "Process kit needs a distinct member with actual collision solids";
    var copy:CabinetExchangePart = {
      id: part.id,
      pose: part.pose,
      hulls: [for (hull in part.hulls) hull.copy()],
      capsules: part.capsules,
      refine: part.refine
    };
    cell.add(copy.id, copy.pose, copy.capsules == null ? [CabinetCollisionProxies.box(copy.hulls)] : null, false,
      copy.capsules == null ? null : [for (cap in copy.capsules) {pose: cap.pose, geometry: cap.geometry}]);
    processParts.push(copy);
    known.set(copy.id, true);
    planner.observationsChanged();
  }
  /** Current actual CAD, including jaw configurations, parked tools, docks and
   * process parts. A frozen query snapshot, never the source design's poses.
   */
  public function collisionParts(?precise:Array<String>):Array<CabinetExchangePart> {
    var parts = [for (part in assets.main) if (!assets.driver.contains(part.id)) part];
    for (id in assets.available) {
      for (part in groupOf(id)) parts.push(part);
    }
    for (part in processParts) parts.push(part);
    var result:Array<CabinetExchangePart> = [for (part in parts) {
      var selected = precise != null && precise.contains(part.id);
      var exact = selected && part.refine != null ? part.refine() : part.hulls;
      {
        id: part.id, pose: cell.pose(part.id),
        hulls: selected ? [for (h in exact) h.copy()] : [CabinetCollisionProxies.box(part.hulls)],
        capsules: part.capsules, refine: part.refine
      };
    }];
    for (id in assets.available) {
      result.push({
        id: "dock/" + id,
        pose: dockOf(id),
        hulls: [for (hull in collar) hull.copy()]
      });
    }
    return result;
  }
  public function toolFrame():Transform3 {
    if (active != "driver" || cell.parent(driverRoot) != master) throw "Fastening requires the picked driver";
    return activeToolFrame();
  }
  function driverCapacity():SceneArtifact.SceneArtifactScrewdriver {
    var tools = assets.scene.robotTools;
    if (tools == null || tools.length == 0) throw "Cabinet tool exchange lost its robot tool";
    var capacity = tools[0].screwdriver;
    if (capacity == null) throw "Cabinet tool exchange lost its screwdriver capacity";
    return capacity;
  }
  public function prepareScrew(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (pickupContact != null || threadContact != null
      || cell.parent(job.screw) != null) {
      throw "Screw phase needs a fresh supplied job";
    }
    var presenter = job.presenter, pickupFrame = job.pickup;
    if (presenter == null || pickupFrame == null) throw "Screw phase needs its named presenter and pickup frame";
    var pickup = worldPose(presenter).compose(processkit.screwdriving.ScrewScenePlan.frame(pickupFrame));
    var actual = worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
    if (actual.translation().sub(pickup.translation()).norm() > 0.00005
      || actual.rotation().angularDistance(pickup.rotation()) > 0.0001) {
      throw "Supplied screw does not match its named presenter mate";
    }
    pickupContact = job;
    planner.observationsChanged();
  }
  public function leavePickup(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (pickupContact == null) return;
    if (pickupContact != job
      || cell.parent(job.screw) != driverCapacity().bitMember) {
      throw "Pickup departure needs its retained screw";
    }
    var presenter = job.presenter, pickupFrame = job.pickup;
    if (presenter == null || pickupFrame == null) throw "Pickup departure needs its named presenter and pickup frame";
    var pickup = worldPose(presenter).compose(processkit.screwdriving.ScrewScenePlan.frame(pickupFrame));
    var expected = processkit.screwdriving.ScrewPlan.along(pickup, -job.approach);
    if (toolFrame().translation().sub(expected.translation()).norm() > 0.00005
      || toolFrame().rotation().angularDistance(expected.rotation()) > 0.0001) {
      throw "Pickup departure needs its qualified retraction";
    }
    pickupContact = null;
    planner.observationsChanged();
  }
  public function pickupScrew(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (!screws.contains(job.screw) || cell.parent(job.screw) != null || active != "driver")
      throw "Pickup needs a new supplied screw and the mounted driver";
    var bit = driverCapacity().bitMember;
    cell.attach(job.screw, bit, processkit.screwdriving.ScrewScenePlan.frame(job.socket),
      cell.pose(bit).inverse().compose(toolFrame()), 0.00005, 0.0001);
    planner.observationsChanged();
  }
  /** Prepare a single identified entry at its actual approach frame. This
   * changes contact policy, not any body pose or clock. */
  public function engageScrew(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (threadContact != null || cell.parent(job.screw) != driverCapacity().bitMember)
      throw "Entry requires its retained screw and no other active thread";
    var presenter = job.presenter;
    if (presenter == null) throw "Entry requires its named presenter";
    var plan = processkit.screwdriving.ScrewScenePlan.plan(job, worldPose(presenter), worldPose(job.frame));
    var expected = processkit.screwdriving.ScrewPlan.along(plan.entry, -plan.approach);
    if (toolFrame().translation().sub(expected.translation()).norm() > 0.00005 || toolFrame().rotation()
      .angularDistance(expected.rotation()) > 0.0001) {
      throw "Entry must start at its qualified actual approach";
    }
    threadContact = job;
    planner.observationsChanged();
    planner.requireExact([job.screw, job.clamped, job.frame, driverCapacity().bitMember]);
  }
  public function requireEngagedScrew(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (threadContact != job || cell.parent(job.screw) != driverCapacity().bitMember)
      throw "Modeled start requires its identified canonical engagement";
    var entry = worldPose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.entry));
    var actual = worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
    if (actual.translation().sub(entry.translation()).norm() > 0.00005
      || actual.rotation().angularDistance(entry.rotation()) > 0.0001) {
      throw "Modeled start is outside its actual CAD entry";
    }
  }
  public function attachScrew(job:materia.project.SceneScrewDefinition.SceneScrew, pose:Transform3):Void {
    if (threadContact != job || cell.parent(job.screw) != driverCapacity().bitMember)
      throw "Accepted retention needs its actually carried engaged screw";
    var seat = worldPose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
    var actual = pose.compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
    if (actual.translation().sub(seat.translation()).norm() > 0.00005
      || actual.rotation().angularDistance(seat.rotation()) > 0.0001) {
      throw "Accepted screw has not reached its CAD seat";
    }
    cell.attach(job.screw, job.frame, Transform3.identity(), cell.pose(job.frame).inverse().compose(pose), 0.00005,
      0.0001);
    planner.observationsChanged();
  }
  public function finishScrew(job:materia.project.SceneScrewDefinition.SceneScrew):Void {
    if (threadContact != job
      || cell.parent(job.screw) != job.frame) {
      throw "Finishing needs its accepted support attachment";
    }
    threadContact = null;
    pickupContact = null;
    planner.observationsChanged();
  }
  public function dispose():Void cell.dispose();
  public static function metric(p:AssemblyFrame):Transform3
    return Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001), new Quat(p.qx, p.qy, p.qz, p.qw));
  static function source(p:Transform3):AssemblyFrame
    return new AssemblyFrame(p.translation().x * 1000, p.translation().y * 1000, p.translation().z * 1000,
      p.rotation().x, p.rotation().y, p.rotation().z, p.rotation().w);
}
