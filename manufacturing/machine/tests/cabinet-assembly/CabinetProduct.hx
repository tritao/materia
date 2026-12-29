import CabinetParts.CabinetHarness;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.process.assembly.AssemblyRecipe;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyCheck;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyOperation;
import materia.machine.standard.SocketHeadCapScrew;

typedef CabinetMember = {id:String, component:MachineComponent, target:AssemblyFrame, parent:String, connector:String};
typedef CabinetConnection = {
  id:String,
  harness:String,
  from:{part:String, connector:String},
  to:{part:String, connector:String}
};
typedef CabinetModuleSpec = {id:String, width:Float, depth:Float, height:Float, x:Float, y:Float};

/** A three-axis cabinet concept with an accessible, horizontally assembled backplate. */
class CabinetProduct {
  public static inline final ID = "cnc-cabinet-concept";
  public static inline final BENCH_X = -440.0;
  public final members:Array<CabinetMember> = [];
  public final connections:Array<CabinetConnection> = [];
  public final moduleSpecs:Array<CabinetModuleSpec> = [
    {id: "controller", width: 92, depth: 70, height: 28, x: -90, y: 65},
    {id: "power", width: 92, depth: 70, height: 45, x: 60, y: 65},
    {id: "drive-x", width: 70, depth: 70, height: 35, x: -100, y: -35},
    {id: "drive-y", width: 70, depth: 70, height: 35, x: 0, y: -35},
    {id: "drive-z", width: 70, depth: 70, height: 35, x: 100, y: -35},
    {id: "terminals", width: 110, depth: 24, height: 20, x: 0, y: -110}
  ];
  public final modules:Array<String>;
  public final plate:CabinetParts;
  public final enclosure:CabinetParts;
  public final cover:CabinetParts;
  final connectorCounts:Map<String, Int> = [];
  final screw = SocketHeadCapScrew.metric("M3", 12);
  // Keep the driver encoder and motor clear of the enclosure walls/bosses.
  final mountHoles:Array<{x:Float, y:Float}> = [
    {x: -152, y: -140},
    {x: 152, y: -140},
    {x: -152, y: 140},
    {x: 152, y: 140}
  ];

  public function new() {
    modules = [for (spec in moduleSpecs) spec.id];
    enclosure = CabinetParts("enclosure", "CUSTOM-CNC-ENCLOSURE-380x340x120", 380, 340, 120);
    final supportBores:Array<materia.machine.component.DrilledCollision.CollisionBore> = [];
    for (spec in moduleSpecs) {
      for (side in [-1, 1]) {
        supportBores.push(materia.machine.component.DrilledCollision.CollisionBore(spec.x + side * (spec.width / 2 - 6),
          spec.y, 1.25));
      }
    }
    plate = CabinetParts("backplate", "CUSTOM-CNC-BACKPLATE-340x300x3", 340, 300, 3, mountHoles, supportBores);
    cover = CabinetParts("cover", "CUSTOM-CNC-COVER-380x340x3", 380, 340, 3,
      [{x: -180, y: -160}, {x: 180, y: -160}, {x: -180, y: 160}, {x: 180, y: 160}]);
    enclosure.target("backplate", 0, 0, 12);
    enclosure.target("cover", 0, 0, 120);
    add("enclosure", enclosure, 0, 0, 0, "", "");
    add("backplate", plate, 0, 0, 12, "enclosure", "backplate");
    for (i in 0...4) {
      final p = mountHoles[i];
      enclosure.target('support${i + 1}', p.x, p.y, 2);
      add('plate-support${i + 1}', CabinetTappedSupport(screw),
        p.x, p.y, 2, "enclosure", 'support${i + 1}');
      add('plate-screw${i + 1}', screw, p.x, p.y, 15, "backplate", 'screw${i + 1}');
    }
    for (spec in moduleSpecs) module(spec.id, spec.width, spec.depth, spec.height, spec.x, spec.y);
    wire("power-controller", "power", "controller", 110);
    for (axis in ["x", "y", "z"]) {
      wire('power-$axis', "power", 'drive-$axis', 105 - ["x", "y", "z"].indexOf(axis) * 5);
      wire('control-$axis', "controller", 'drive-$axis', 20 - ["x", "y", "z"].indexOf(axis) * 5);
    }
    wire("control-terminals", "controller", "terminals", -80);
    add("cover", cover, 0, 0, 120, "enclosure", "cover");
    for (i in 0...4) {
      final p = cover.holes[i];
      // Bosses provide actual material beneath each cover screw; threads remain semantic.
      enclosure.target('cover-boss${i + 1}', p.x, p.y, 2);
      add('cover-boss${i + 1}', CabinetTappedSupport(screw, 118),
        p.x, p.y, 2, "enclosure", 'cover-boss${i + 1}');
      add('cover-screw${i + 1}', screw, p.x, p.y, 123, "cover", 'screw${i + 1}');
    }
  }

  function add(id:String, component:MachineComponent, x:Float, y:Float, z:Float, parent:String, connector:String):Void
    members.push({
      id: id,
      component: component,
      target: AssemblyFrames.translation(x, y, z),
      parent: parent,
      connector: connector
    });

  public function member(id:String):CabinetMember {
    for (entry in members) {
      if (entry.id == id) return entry;
    }
    throw 'Unknown cabinet part "$id"';
  }

  function module(id:String, width:Float, depth:Float, height:Float, x:Float, y:Float):Void {
    final holes = [{x: -width / 2 + 6, y: 0.0}, {x: width / 2 - 6, y: 0.0}];
    final part = CabinetParts("module", "CUSTOM-CNC-" + id.toUpperCase(), width, depth, height, holes);
    plate.target(id, x, y, 13);
    add(id, part, x, y, 25, "backplate", id);
    for (i in 0...2) {
      plate.target('$id-support${i + 1}', x + holes[i].x, y, 3);
      add('$id-support${i + 1}', CabinetTappedSupport(screw),
        x + holes[i].x, y, 15, "backplate", '$id-support${i + 1}');
      add('$id-screw${i + 1}', screw, x + holes[i].x, y, 28, id, 'screw${i + 1}');
    }
  }

  function wire(id:String, from:String, to:String, lane:Float):Void {
    final a = member(from);
    final b = member(to);
    final ac = cast(a.component, CabinetParts);
    final bc = cast(b.component, CabinetParts);
    final index = connections.length;
    function terminal(part:String, component:CabinetParts):Float {
      final count = connectorCounts.exists(part) ? connectorCounts.get(part) : 0;
      connectorCounts.set(part, count + 1);
      return -(component.width - 22) / 2 + 10 + count * 8;
    }
    final ax = a.target.x + terminal(from, ac);
    final bx = b.target.x + terminal(to, bc);
    final level = 78.0 + index * 4.5;
    final ay = a.target.y + (ac.depth - 8) / 2;
    final by = b.target.y + (bc.depth - 8) / 2;
    final az = a.target.z + ac.height;
    final bz = b.target.z + bc.height;
    ac.target(id, ax - a.target.x, ay - a.target.y, ac.height);
    bc.target(id, bx - b.target.x, by - b.target.y, bc.height);
    final route = [
      {x: ax, y: ay, z: az},
      {x: ax, y: ay, z: level},
      {x: ax, y: lane, z: level},
      {x: bx, y: lane, z: level},
      {x: bx, y: by, z: level},
      {x: bx, y: by, z: bz}
    ];
    add('harness-$id', CabinetHarness(id, route), 0, 0, 0, "", "");
    connections.push({id: id, harness: 'harness-$id', from: {part: from, connector: id},
      to: {part: to, connector: id}});
  }

  /** Design-only seated connections for CAD discovery; no execution is implied. */
  public function controllerMountingAssembly(?screws:Array<Int>):MachineAssembly
    return moduleMountingAssembly(["controller"], screws);

  /** The same real backplate, supports, modules and screws for any named subset. */
  public function moduleMountingAssembly(selected:Array<String>, ?screws:Array<Int>):MachineAssembly {
    if (selected == null || selected.length == 0) throw "Backplate design needs named modules";
    final result = MachineAssembly();
    final ids = ["backplate"];
    final seen:Map<String, Bool> = [];
    final indices = screws ?? [1, 2];
    for (i in 0...indices.length) {
      if ((indices[i] != 1 && indices[i] != 2) || indices.indexOf(indices[i]) != i)
        throw "Module mounting needs distinct existing screw indices";
    }
    for (id in selected) {
      if (!modules.contains(id) || seen.exists(id)) throw "Backplate design needs distinct existing modules";
      seen.set(id, true);
      ids.push(id);
      ids.push(id + "-support1");
      ids.push(id + "-support2");
      for (index in indices) ids.push('$id-screw$index');
    }
    for (id in ids) {
      final entry = member(id);
      result.addComponent(id, entry.component, entry.target);
      if (ids.contains(entry.parent)) {
        result.addMate(id + "-seat", AssemblyJointType.Fixed,
          entry.parent, entry.connector, id, id.contains("screw") ? "head" : "mount");
      }
    }
    return result;
  }

  /** Mates describe the finished product only. Kitted/staged scenes have independent occurrences. */
  public function assembly(?completed:Array<String>, finished:Bool = true, backplateOnly:Bool = false):MachineAssembly {
    final assembly = MachineAssembly();
    if (!finished) {
      assembly.addComponent("fixture",
        CabinetParts("fixture", "CUSTOM-BACKPLATE-FIXTURE", 360, 320, 20),
        AssemblyFrames.translation(BENCH_X, 0, 0));
    }
    final installed = Map<String, Bool>();
    if (completed != null) {
      for (id in completed) {
        for (part in recipe().operation(id).parts) installed.set(part, true);
      }
    }
    final inEnclosure = finished || (completed != null && completed.contains("install-backplate"));
    var slot = 0;
    var harnessSlot = 0;
    for (entry in members) {
      if (backplateOnly && (entry.id == "enclosure" || (entry.id).startsWith("cover")
        || (entry.id).startsWith("plate-support") || (entry.id).startsWith("plate-screw"))) {
        continue;
      }
      var pose = entry.target;
      if (!finished) {
        if (entry.id == "enclosure" || (entry.id).startsWith("plate-support") || (entry.id).startsWith("cover-boss")) {
          // Purchased shell arrives with mounting supports fitted.
        } else if (entry.id == "backplate" || installed.exists(entry.id)) {
          if (!inEnclosure && entry.id != "cover" && !(entry.id).startsWith("cover-screw"))
            pose = AssemblyFrames.translation(entry.target.x + BENCH_X, entry.target.y, entry.target.z + 8);
        } else {
          // Separate kit lanes keep large covers, modules, fasteners and route envelopes readable.
          if (entry.id == "cover") pose = AssemblyFrames.translation(440, -400, 0);
          else if ((entry.id).startsWith("harness-")) {
            pose = AssemblyFrames.translation(440 + (harnessSlot % 4) * 400, -850 - (harnessSlot / 4).toInt() * 360, 0);
            harnessSlot++;
          }
          else {
            pose = AssemblyFrames.translation(420 + (slot % 6) * 120, 100 + (slot / 6).toInt() * 100, 15);
            slot++;
          }
        }
      }
      assembly.addComponent(entry.id, entry.component, pose);
      if (finished && entry.parent != "") {
        assembly.addMate(entry.id + "-seat", AssemblyJointType.Fixed,
          entry.parent, entry.connector, entry.id, entry.id.contains("screw") ? "head" : "mount");
      }
    }
    return assembly;
  }

  public function recipe():AssemblyRecipe {
    final operations:Array<AssemblyOperation> = [];
    function op(id:String, label:String, skill:String, executor:String, requires:Array<String>, parts:Array<String>,
        tools:Array<String>, checks:Array<AssemblyCheck>, recovery:String):Void
      operations.push({
        id: id,
        label: label,
        skill: skill,
        executor: executor,
        requires: requires,
        parts: parts,
        tools: tools,
        checks: checks,
        recovery: recovery
      });
    function inspect(id:String, part:String):AssemblyCheck return {id: id, kind: "inspection", subject: part};
    function pose(part:String):AssemblyCheck return {
      id: part + "-seated",
      kind: "pose",
      subject: part,
      positionToleranceMm: 0.5,
      angleToleranceRad: 0.02
    };
    function fastening(parts:Array<String>):Array<AssemblyCheck> return [for (part in parts) {
      id: part + "-secured",
      kind: "fastener",
      subject: part,
      fasteningScope: "installed"
    }];
    op("fixture-backplate", "Locate and clamp backplate", "fixture", "operator", [], ["backplate"], ["fixture"],
      [inspect("fixture-clamped", "backplate")], "Re-seat the plate against the fixture datums and re-clamp.");
    for (id in modules) {
      final supports = [for (i in 1...3) '$id-support$i'];
      final screws = [for (i in 1...3) '$id-screw$i'];
      op('supports-$id', 'Install $id standoffs', "install-standoffs", "operator", ["fixture-backplate"], supports,
        ["hex-driver"], [for (part in supports) inspect(part + "-secured", part)], "Replace or re-seat the standoff.");
      op('place-$id', 'Place $id module', "pick-align-place", "robot", ['supports-$id'], [id], ["gripper"],
        [pose(id)], "Retract to approach clearance, regrasp and retry alignment.");
      op('fasten-$id', 'Fasten $id module', "screwdrive", "robot", ['place-$id'], screws, ["screwdriver"],
        fastening(screws), "Stop, retract and inspect seating or cross-threading before retrying.");
    }
    for (connection in connections) {
      op('connect-${connection.id}', 'Connect ${connection.id} harness',
        "route-plug-harness", "operator",
        ['fasten-${connection.from.part}', 'fasten-${connection.to.part}'], [connection.harness], ["gripper"],
        [{id: connection.id + "-connected", kind: "connection", subject: connection.id}],
        "Disconnect, verify endpoint identity and orientation, then reroute and reconnect both ends.");
    }
    final connected = [for (connection in connections) 'connect-${connection.id}'];
    op("inspect-backplate", "Inspect mounted modules and harness routes", "inspect", "operator", connected,
      ["backplate"], ["inspection-camera"],
      [inspect("backplate-inspected", "backplate")], "Return to the affected mounting or harness operation.");
    op("test-backplate", "Verify connection map and bench function", "electrical-test", "test-station",
      ["inspect-backplate"], ["backplate"],
      ["test-station"], [inspect("bench-test-passed", "backplate")],
      "Diagnose the failed connection and repeat inspection and testing.");
    op("release-fixture", "Release the backplate fixture", "unclamp", "operator", ["test-backplate"], ["backplate"],
      ["fixture"],
      [inspect("fixture-released", "backplate")], "Confirm every clamp has cleared the lift path.");
    op("install-backplate", "Lift populated backplate into enclosure", "pick-align-place", "robot", ["release-fixture"],
      ["backplate"],
      ["backplate-lifter"], [pose("backplate")], "Retract, check enclosure clearance and relocate the backplate.");
    final plateScrews = [for (i in 1...5) 'plate-screw$i'];
    op("fasten-backplate", "Secure backplate to enclosure supports", "screwdrive", "robot", ["install-backplate"],
      plateScrews,
      ["screwdriver"], fastening(plateScrews), "Support the backplate and inspect the failed fastening.");
    op("inspect-cabinet", "Verify cabinet assembly before closure", "inspect", "operator", ["fasten-backplate"],
      ["enclosure"],
      ["inspection-camera"], [inspect("cabinet-inspected", "enclosure")],
      "Correct the affected operation and repeat cabinet inspection.");
    op("place-cover", "Place enclosure cover", "pick-align-place", "robot", ["inspect-cabinet"], ["cover"],
      ["backplate-lifter"],
      [pose("cover")], "Lift clear and check for trapped harnesses or obstructions.");
    final coverScrews = [for (i in 1...5) 'cover-screw$i'];
    op("fasten-cover", "Secure enclosure cover", "screwdrive", "robot", ["place-cover"], coverScrews,
      ["screwdriver"], fastening(coverScrews), "Re-seat the cover and inspect the failed screw.");
    op("accept-product", "Record final product acceptance", "inspect", "operator", ["fasten-cover"], ["enclosure"],
      ["test-station"],
      [inspect("product-accepted", "enclosure")], "Reopen and resolve the reported assembly defect.");
    for (i in 0...operations.length) {
      final operation = operations[i];
      if (operation.skill == "pick-align-place") {
        final part = operation.parts[0];
        final entry = member(part);
        final pick = {part: part, connector: "grasp"};
        final place = {part: entry.parent, connector: entry.connector};
        operations[i] = {
          id: operation.id,
          label: operation.label,
          skill: operation.skill,
          executor: operation.executor,
          requires: operation.requires,
          parts: operation.parts,
          tools: operation.tools,
          checks: operation.checks,
          recovery: operation.recovery,
          pick: pick,
          place: place,
          approachMm: 40
        };
        member(pick.part).component.connector(pick.connector);
        member(place.part).component.connector(place.connector);
      }
    }
    return AssemblyRecipe({
      version: AssemblyRecipe.VERSION,
      product: ID,
      lengthUnit: "mm",
      parts: [for (entry in members) entry.id],
      tools: [
        "fixture",
        "gripper",
        "hex-driver",
        "screwdriver",
        "backplate-lifter",
        "inspection-camera",
        "test-station"
      ],
      connections: [for (entry in connections) entry.id],
      operations: operations
    });
  }
}
