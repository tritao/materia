import hobber.HobberComponents;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.assembly.AssemblySets;
import materia.machine.assembly.MachineAssembly;
import materia.machine.standard.DowelPin;
import materia.machine.standard.HexNut;

class SceneGroupTests {
  static function expect(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  public static function main():Void {
    HobberComponents.install();
    final child = MachineAssembly();
    child.group("Drive");
    child.addComponent("nut", HexNut.metric("M5"));
    child.group("Structure");
    child.addComponent("pin", DowelPin.metric("5", 16));
    final parent = MachineAssembly();
    parent.group("X axis");
    parent.include("unit", child);
    parent.withGroup("Bed", () -> parent.addComponent("base", HexNut.metric("M5")));
    parent.addComponent("fixed", HexNut.metric("M5"));
    expect(parent.functionalGroups().get("fixed") == "X axis", "group scope restores previous group");
    expect(parent.functionalGroups().get("unit/nut") == "X axis/unit/Drive",
      "included path retains group and include identity");
    child.assignGroup("nut", "Changed");
    expect(parent.functionalGroups().get("unit/nut") == "X axis/unit/Drive", "include is an owned snapshot");
    final restored = MachineAssembly.decode(parent.encode());
    expect(restored.functionalGroups().get("unit/pin") == "X axis/unit/Structure",
      "wire preserves nested group ownership");
    expect(restored.checkGroups().items.length == 0, "all members grouped");
    expect(parent.sets().map(s -> s.id + ":" + s.members.join(",")).join("|") == restored.sets().map(s -> s.id + ":"
      + s.members.join(",")).join("|"), "derived set order survives description sorting");
    expect(std.wire.JsonWire.encode(parent.describe()) == std.wire.JsonWire.encode(restored.describe()),
      "description roundtrip is lossless");
    final expanded = materia.assembly.AssemblyDefinitionFlattener.flattenView(parent.describe().mechanical);
    expect(expanded.occurrences.filter(o -> o.id == "unit/nut")[0].groupPath
      == parent.functionalGroups().get("unit/nut"), "nested and flat exports agree on ownership");
    final fallback = MachineAssembly();
    fallback.addComponent("nut", HexNut.metric("M5"));
    parent.include("fallback", fallback);
    expect(parent.functionalGroups().get("fallback/nut") == "X axis/fallback" && parent.checkGroups().items.length == 0,
      "include supplies ownership to ungrouped descendants");
    // An include that is its group: no second folder named after the include, through encode/decode and the flat export.
    final unit = MachineAssembly();
    unit.group("Drive");
    unit.addComponent("nut", HexNut.metric("M5"));
    final host = MachineAssembly();
    host.includeAsGroup("Machine", "machine", unit);
    host.includeAsGroup("Shell", "shell", fallback);
    expect(host.functionalGroups().get("machine/nut") == "Machine/Drive",
      "include as group puts its groups directly under it");
    expect(host.functionalGroups().get("shell/nut") == "Shell", "include as group owns its ungrouped members");
    final hostRestored = MachineAssembly.decode(host.encode());
    expect(hostRestored.functionalGroups().get("machine/nut") == "Machine/Drive",
      "include as group survives the description");
    final hostFlat = materia.assembly.AssemblyDefinitionFlattener.flattenView(host.describe().mechanical);
    expect(hostFlat.occurrences.filter(o -> o.id == "machine/nut")[0].groupPath == "Machine/Drive",
      "flat export agrees with include as group");
    expect(hostFlat.occurrences.filter(o -> o.id == "shell/nut")[0].groupPath == "Shell",
      "flat export gives ungrouped members the include's group");
    final baseDefinition = restored.definition();
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: baseDefinition.schemaVersion,
      id: baseDefinition.id,
      lengthUnit: baseDefinition.lengthUnit,
      definitions: baseDefinition.definitions,
      occurrences: baseDefinition.occurrences,
      joints: [
        {
          id: "X",
          type: "prismatic",
          role: "tree",
          parent: "base",
          parentConnector: "front",
          child: "fixed",
          childConnector: "front",
          axis: AssemblyVector(1.0, 0.0, 0.0),
          limits: {lower: null, upper: null, velocity: null, effort: null},
          defaultValue: 0
        },
        {
          id: "mount",
          type: "fixed",
          role: "tree",
          parent: "fixed",
          parentConnector: "front",
          child: "unit/nut",
          childConnector: "front",
          axis: AssemblyVector(1.0, 0.0, 0.0),
          limits: {lower: null, upper: null, velocity: null, effort: null},
          defaultValue: 0
        }
      ],
      couplings: baseDefinition.couplings,
      assemblies: baseDefinition.assemblies,
      exposedConnectors: baseDefinition.exposedConnectors,
      mates: baseDefinition.mates,
      actuators: baseDefinition.actuators,
      encoders: baseDefinition.encoders,
      elasticNetworks: baseDefinition.elasticNetworks,
      sensors: baseDefinition.sensors,
      switches: baseDefinition.switches
    };
    final sets = AssemblySets.derive(definition);
    final moving = sets.filter(s -> s.id == "moves:X")[0].members;
    expect(moving.length == 2 && moving.contains("fixed") && moving.contains("unit/nut"),
      "moves-with follows fixed descendants only");
    expect(sets.filter(s -> s.id == "kind:Fasteners")[0].members.length == 3, "fasteners from BOM identity");
    expect(sets.filter(s -> s.id == "kind:Dowels")[0].members.join(",") == "unit/pin", "dowels from BOM identity");
    expect(sets.filter(s -> s.id == "kind:Purchased")[0].members.length == 4, "procurement category");
    final categories = MachineAssembly();
    categories.group("Fixtures");
    categories.addComponent("shield", hobber.HobberChipCover(hobber.HobberSkeleton.reference()));
    categories.addComponent("insert", materia.machine.structural.CastInsert(materia.machine.component.ComponentValues()
      .setToken("role", materia.casting.InsertSpec.InsertRole.GenericMount)));
    categories.addComponent("motor", materia.machine.motion.NemaStepper.frame(23));
    categories.addComponent("nutMount", materia.machine.milling.MillYNutMount());
    categories.addComponent("ballNut", materia.machine.motion.BallNut());
    categories.addComponent("rotor", materia.machine.hobbing.HobSpindlePart());
    final byKind = categories.sets();
    expect(byKind.filter(s -> s.id == "kind:Purchased")[0].members.contains("rotor"),
      "bundled physical subparts inherit their explicit purchase ownership");
    expect(!byKind.any(s -> s.id == "kind:Fasteners"),
      "ball nuts and nut brackets are motion parts, not fastening hardware");
    expect(byKind.filter(s -> s.id == "kind:Covers and wipers")[0].members.join(",") == "shield",
      "covers from recipe metadata");
    expect(byKind.filter(s -> s.id == "kind:Made")[0].members.contains("shield"), "made from procurement intent");
    expect(byKind.filter(s -> s.id == "kind:Castings and inserts")[0].members.join(",") == "insert",
      "castings and inserts from recipe metadata");
    expect(byKind.filter(s -> s.id == "kind:Electrical")[0].members.join(",") == "motor",
      "electrical from typed component interfaces");
    final plain = MachineAssembly();
    plain.addComponent("nut", HexNut.metric("M5"));
    expect(plain.checkGroups().items.length == 1 && plain.functionalGroups().get("nut") == "Ungrouped",
      "migration warning");
    var rejected = false;
    try plain.group("bad//path") catch (_:Exception) rejected = true;
    expect(rejected, "invalid paths rejected");
    rejected = false;
    final baseOld = parent.describe();
    final old = {
      schemaVersion: baseOld.schemaVersion - 1,
      mechanical: baseOld.mechanical,
      machine: baseOld.machine,
      subassemblies: baseOld.subassemblies
    };
    try MachineAssembly.fromDescription(old) catch (_:Exception) rejected = true;
    expect(rejected, "old schema rejected");
    println("Scene group library tests passed (22 checks)");
  }
}
