import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.design.DesignInterfaces;
import materia.machine.design.DesignRequirement;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.AssemblyDesignChecks;

/** A pump bearing housing, not a mill: the evaluator must not know member names,
 * global orientation, hole sizes, phase membership or supplier geometry.
 */
class DesignInterfaceTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  public static function main():Void {
    run();
    println('Generic design interfaces: $assertions assertions passed');
  }
  public static function run():Int {
    assertions = 0;
    final registry = MachineKitComponents.standard();
    registry.register(DesignFixturePart.recipeType());
    final pump = fixture();
    final audit = AssemblyDesignChecks.check(pump);
    audit.throwIfErrors();
    check(!audit.hasErrors(), "pump assembly passes shared checker");
    final physical = MachineAssembly();
    physical.include("pump", fixture());
    physical.addComponent("signal", DesignSignalFixture());
    AssemblyDesignChecks.check(physical).throwIfErrors();
    check(true, "logical components do not obstruct service tools");
    final hexPump = fixture();
    hexPump.replaceComponent("clamp", materia.machine.standard.HexBolt.metric("M6", 16));
    AssemblyDesignChecks.check(hexPump).throwIfErrors();
    check(true, "hex bolt uses same generic fastener binding");
    final counterbored = fixture();
    counterbored.replaceComponent("housing",
      DesignFixturePart(ComponentValues().setBoolean("counterbored", true)));
    check(!AssemblyDesignChecks.check(counterbored).hasErrors(),
      "counterbore leaves sufficient full-thread engagement for the declared screw");
    counterbored.replaceComponent("clamp", SocketHeadCapScrew.metric("M6", 12));
    final shortCounterbore = AssemblyDesignChecks.check(counterbored);
    check(shortCounterbore.items.any(item -> item.message.contains("thread engagement")),
      "counterbore depth cannot count as full-thread engagement");
    final rebuilt = MachineAssembly.decode(pump.encode(), registry);
    check(rebuilt.designRequirements().length == pump.designRequirements().length,
      "requirements survive recipe roundtrip");
    AssemblyDesignChecks.check(rebuilt).throwIfErrors();
    check(true, "rebuilt pump passes same checks");
    final pose = F.compose(F.translation(100, 80, 60), F.turnY(0.7));
    final nested = MachineAssembly();
    nested.include("pump", rebuilt, pose);
    final restored = MachineAssembly.decode(nested.encode(), registry);
    AssemblyDesignChecks.check(restored).throwIfErrors();
    check(true, "rotated nested pump passes");
    final screwReq = restored.designRequirements()[0];
    check(switch (screwReq) {
      case FastenerJoint(_, s, t, through):
        s == "pump/clamp" && t.member == "pump/housing" && through[0].member == "pump/cover";
      case _:
        false;
    }, "nested interface references remapped");
    final snapshot = restored.snapshot();
    check(snapshot.designRequirements().length == 2, "snapshot retains requirements");
    // The machine adds a guard after the pump was built. WholeAssembly must
    // see it even though the pump itself knows nothing about the guard.
    final guard = F.compose(pose, F.translation(12, 0, 25));
    nested.addComponent("guard", DesignFixturePart(ComponentValues().setBoolean("plate", true)), guard);
    final blocked = AssemblyDesignChecks.check(nested);
    check(blocked.items.any(e -> e.code == "design.access-blocked" && e.subject.contains("guard")),
      "parent guard obstructs nested lubrication port");
    for (mode in [
      "short",
      "long",
      "size",
      "direction",
      "offset",
      "thin",
      "undrilled",
      "missing",
      "stack",
      "missing-through",
      "bad-frame",
      "pitch"
    ]) {
      var bad = fixture();
      switch (mode) {
        case "pitch":
          bad.replaceComponent("clamp",
            materia.machine.standard.HexBolt.custom({
              size: "M6",
              diameter: 6,
              pitch: 0.75,
              acrossFlats: 10,
              headHeight: 4,
              tapDrill: 5.2,
              clearanceFine: 6.4,
              clearanceMedium: 6.6,
              clearanceCoarse: 7
            },
            16));
        case "short":
          bad.replaceComponent("clamp", SocketHeadCapScrew.metric("M6", 8));
        case "long":
          bad.replaceComponent("clamp", SocketHeadCapScrew.metric("M6", 25));
        case "size":
          bad.replaceComponent("clamp", SocketHeadCapScrew.metric("M5", 16));
        case "thin":
          bad.replaceComponent("housing", DesignFixturePart(ComponentValues().setBoolean("thin", true)));
        case "undrilled":
          bad.replaceComponent("housing", DesignFixturePart(ComponentValues().setBoolean("undrilled", true)));
        case "missing-through":
          bad.addDesignRequirement(FastenerJoint("empty-stack", "clamp", {member: "housing", feature: "fixing"}, []));
        case "bad-frame":
          bad.addDesignRequirement(AccessPath("bad-frame",
            {member: "housing", feature: "lubrication"},
            [{id: "tool", frame: AssemblyFrame(0, 0, 0, 0, 0, 0, 2), volume: CylinderVolume(4, 1, 16)}],
            [],
            WholeAssembly));
        case "missing":
          bad.addDesignRequirement(FastenerJoint("missing", "clamp", {member: "housing", feature: "absent"}, []));
        case "direction", "offset", "stack":
          final altered = MachineAssembly();
          altered.addComponent("housing", DesignFixturePart());
          altered.addComponent("cover",
            DesignFixturePart(ComponentValues().setBoolean("plate", true)),
            F.translation(0, 0, mode == "stack" ? -5 : -4));
          altered.addComponent("clamp",
            SocketHeadCapScrew.metric("M6", 16),
            mode == "direction" ? F.translation(0, 0, -4) : F.fromRotationMatrix(1,
            0,
            -4,
            [1, 0, 0, 0, -1, 0, 0, 0, -1]));
          for (r in bad.designRequirements()) altered.addDesignRequirement(r);
          bad = altered;
        case _:
      }
      check(AssemblyDesignChecks.check(bad).hasErrors(), 'shared checker rejects $mode');
    }
    // A bench phase excludes the guard explicitly, unlike a service pose.
    final bench = MachineAssembly();
    bench.include("pump", fixture());
    bench.addComponent("guard", DesignFixturePart(), F.translation(12, 0, 25));
    bench.addDesignRequirement(AccessPath("bench",
      {member: "pump/housing", feature: "lubrication"},
      [{id: "tool", frame: F.identity(), volume: CylinderVolume(4, 1, 16)}],
      [],
      InstalledMembers(["pump/housing"])));
    final benchAudit = AssemblyDesignChecks.check(bench);
    check(!benchAudit.items.any(e -> e.subject.startsWith("bench/")),
      "declared bench phase uses only installed parts");
    final moving = fixture([{joint: "guard-slide", value: 100}]);
    final posed = MachineAssembly();
    posed.include("unit", moving, pose);
    final savedPose = MachineAssembly.decode(posed.encode(), registry);
    AssemblyDesignChecks.check(savedPose).throwIfErrors();
    check(true, "nested saved service pose moves cover clear of port");
    final badPose = fixture([{joint: "guard-slide", value: 0}]);
    check(AssemblyDesignChecks.check(badPose).hasErrors(), "closed service cover blocks port");
    final invalidPose = fixture([{joint: "not-a-joint", value: 100}]);
    check(AssemblyDesignChecks.check(invalidPose).hasErrors(), "unknown service joint rejected");
    final old = MachineAssembly();
    old.addComponent("housing", DesignFixturePart());
    final baseLegacy = old.describe();
    final legacy = {
      schemaVersion: 19,
      mechanical: baseLegacy.mechanical,
      machine: baseLegacy.machine,
      subassemblies: baseLegacy.subassemblies
    };
    var rejected = false;
    try MachineAssembly.fromDescription(legacy,
      registry) catch (error:Exception) rejected = '$error'.contains("unsupported");
    check(rejected, "previous assembly schema is rejected");
    final baseMalformed = old.describe();
    final malformedMachine = baseMalformed.machine;
    final malformed = {
      schemaVersion: baseMalformed.schemaVersion,
      mechanical: baseMalformed.mechanical,
      subassemblies: baseMalformed.subassemblies,
      machine: {
        members: malformedMachine.members,
        memberConnectors: malformedMachine.memberConnectors,
        connectorExposures: malformedMachine.connectorExposures,
        portConnections: malformedMachine.portConnections,
        portExposures: malformedMachine.portExposures,
        transmissions: malformedMachine.transmissions,
        beltPaths: malformedMachine.beltPaths,
        motors: malformedMachine.motors,
        encoders: malformedMachine.encoders,
        bomExtras: malformedMachine.bomExtras,
        cylinders: malformedMachine.cylinders,
        sensors: malformedMachine.sensors,
        switches: malformedMachine.switches,
        designRequirements: materia.machine.testing.MissingValue.like(malformedMachine.designRequirements),
        counterbalances: malformedMachine.counterbalances,
        switchSources: malformedMachine.switchSources
      }
    };
    rejected = false;
    try MachineAssembly.fromDescription(malformed,
      registry) catch (error:Exception) rejected = '$error'.contains("Missing machine design requirements");
    check(rejected, "current schema requires design requirements even when empty");
    final emptyText = old.encode();
    final nullRequirements = emptyText.replace('["14:designRequirements",[]]', '["14:designRequirements",null]');
    check(nullRequirements != emptyText, "negative wire fixture changes only the required array");
    var wireError = "";
    try MachineAssembly.decode(nullRequirements, registry) catch (error:Exception) wireError = '$error';
    check(wireError.contains("Expected JSON wire"),
      "wire input cannot replace the required requirements array with null: " + wireError);
    final refs = rebuilt.designRequirements();
    refs.pop();
    check(rebuilt.designRequirements().length == 2, "requirements accessor is a defensive copy");
    return assertions;
  }
  static function fixture(?servicePose:Array<DesignJointValue>):MachineAssembly {
    final a = MachineAssembly();
    a.addComponent("housing", DesignFixturePart());
    a.addComponent("cover",
      DesignFixturePart(ComponentValues().setBoolean("plate", true)),
      F.translation(0, 0, -4));
    a.addComponent("clamp",
      SocketHeadCapScrew.metric("M6", 16),
      F.fromRotationMatrix(0, 0, -4, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
    a.addDesignRequirement(FastenerJoint("cover-clamp",
      "clamp",
      {member: "housing", feature: "fixing"},
      [{member: "cover", feature: "clearance"}]));
    if (servicePose != null) {
      a.addComponent("service-cover", DesignFixturePart(ComponentValues().setBoolean("plate", true)));
      a.addMemberConnector("housing", "cover-slide", F.translation(12, 0, 25));
      a.addMateOnAxis("guard-slide",
        "prismatic",
        "housing",
        "cover-slide",
        "service-cover",
        "mount",
        {axis: AssemblyVector(0, 1, 0), value: 0, limits: {lower: 0, upper: 100, effort: null, velocity: null}});
    }
    a.addDesignRequirement(AccessPath("lubrication",
      {member: "housing", feature: "lubrication"},
      [{id: "connector", frame: F.identity(), volume: CylinderVolume(4, 1, 16)}],
      servicePose ?? [],
      WholeAssembly));
    return a;
  }
}

private class DesignFixturePart extends MachineComponent {
  static var recipe:Null<ComponentType>;
  static function parameters():Array<ComponentParameter> return [
    P.flag("plate", false),
    P.flag("thin", false),
    P.flag("undrilled", false),
    P.flag("counterbored", false)
  ];
  public static function recipeType():ComponentType {
    if (recipe == null) {
      recipe = ComponentType("test.design.pump-part",
        parameters(), v -> DesignFixturePart(v));
    }
    return recipe;
  }
  public function new(?v:ComponentValues) {
    v = P.resolve(parameters(), v);
    super("PUMP-PART", "Pump bearing housing/cover", "steel", false, v);
    addConnector("mount", Mount, F.identity());
    final plate = v.boolean("plate");
    final thread:Null<BlindThreadInterface> = plate ? null : {
      spec: materia.machine.standard.FastenerThreads.coarse(6).mating(),
      tapDrill: 5,
      usableDepth: 14,
      cylindricalDepth: 15,
      point: 1.5,
      stock: 20,
      minEngagement: 6,
      minTipGap: 1,
      minBack: 3
    };
    addFacet(DesignInterfaces([{
      id: plate ? "clearance" : "fixing",
      frame: F.identity(),
      radius: plate ? 3.3 : 2.5,
      depth: plate ? 4 : 16.5,
      minWall: 4,
      minClearance: 0.4,
      thread: thread,
      counterbore: v.boolean("counterbored") ? {
        radius: 6, depth: 4, bearingDepth: 4
      }
        : null,
      approach: null
    }],
      plate ? [] : [{id: "lubrication", frame: F.translation(12, 0, 20), kind: LubricationPort}], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final v = values();
    final plate = v.boolean("plate");
    final body = b.block(v.boolean("thin") ? 12 : 40, 40, plate ? 4 : 20);
    if (v.boolean("undrilled")) return body;
    final interfaces = DesignInterfaces.of(this);
    if (interfaces == null) throw "Missing design interfaces";
    final drilling = interfaces.recordDrilling(b);
    return b.cutAll(body, drilling.tools, drilling.labels);
  }
}

private class DesignSignalFixture extends MachineComponent {
  public function new() {
    super("SIGNAL", "Logical pump service signal");
  }
  override public function hasGeometry():Bool return false;
}
