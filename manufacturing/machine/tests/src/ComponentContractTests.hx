import CadKit;
import MachineKitTestSupport.annulus;
import MachineKitTestSupport.bounds;
import MachineKitTestSupport.check;
import MachineKitTestSupport.checkOverlap;
import MachineKitTestSupport.connectorNames;
import MachineKitTestSupport.near;
import MachineKitTestSupport.placedAt;
import MachineKitTestSupport.solid;
import MachineKitTestSupport.throws;
import materia.cad.InertiaTensor;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.InstancePath;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.component.Bom;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.MassProperties.MassSource;
import materia.machine.component.PortInterface;
import materia.machine.component.PortInterfaces;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import materia.machine.document.MachineKitRecipes;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.structural.RectTube;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import std.test.Shards;

/** What every component answers for: mass, ports, assembly and shared previews. */
class ComponentContractTests {
  public static function massProperties():Void {
    final tube = MassTestTube();
    final expected = (40 * 20 - 36 * 16) * 100 * 1e-9 * 2700;
    near(tube.massProperties().mass, expected, "rectangular tube analytic mass", 1e-9);
    near(tube.massProperties().centreOfMass.z, 50, "tube centre of mass");
    check(MassTestTube().massProperties().mass > 0, "Geometry-only override must provide computed mass");
    check(tube.massProperties() == tube.massProperties(), "component mass estimate is cached");
    check(switch tube.massProperties().source {
      case Computed(Preview):
        true;
      default:
        false;
    }, "preview mass source");
    tube.setMaterial("steel");
    near(tube.massProperties().mass, expected * 7850 / 2700, "material change refreshes mass", 1e-9);
    final declared = MassTestBlock(0.5).massProperties();
    near(declared.mass, 0.5, "declared mass overrides geometry");
    near(declared.centreOfMass.x, 1, "declared centre of mass");
    check(switch declared.source {
      case Declared:
        true;
      default:
        false;
    }, "declared mass source");
    check(declared.inertia == null, "declared mass does not silently invent inertia");
    throws(() -> MasslessTestPart().massProperties(), "has no geometry or declared mass");

    final block = MassTestBlock();
    final assembly = MachineAssembly();
    assembly.addComponent("a", block);
    assembly.addComponent("b", block);
    throws(() -> assembly.encode(), "Code-only member");
    assembly.addMate("link", "fixed", "a", "right", "b", "origin");
    assembly.addBomItem({partNumber: "RAIL-CUT", description: "Unmodelled rail", quantity: 1, material: "steel"});
    final combined = assembly.massProperties();
    near(combined.mass, 0.0054, "two block mass", 1e-9);
    near(combined.centreOfMass.x, 10, "solved assembly centre of mass x");
    near(combined.centreOfMass.z, 5, "solved assembly centre of mass z");
    final childFirst = MachineAssembly();
    for (id in ["a", "b", "c"]) childFirst.addComponent(id, block);
    childFirst.addMate("second", "fixed", "b", "right", "c", "origin");
    childFirst.addMate("first", "fixed", "a", "right", "b", "origin");
    final childFirstPoses = childFirst.solvedPoses();
    final middlePose = childFirstPoses.get("b");
    final leafPose = childFirstPoses.get("c");
    if (middlePose == null || leafPose == null) throw "Child-first MachineAssembly poses are missing";
    near(middlePose.x, 20, "child-first MachineAssembly middle pose");
    near(leafPose.x, 40, "child-first MachineAssembly leaf pose");
    final combinedInertia = combined.inertia ?? throw "combined assembly has no inertia";
    near(combinedInertia.xx, 0.09, "two block axial inertia", 1e-8);
    near(combinedInertia.yy, 0.63, "parallel axis inertia", 1e-8);
    near(combinedInertia.zz, 0.63, "parallel axis inertia about z", 1e-8);
    check(combined.unaccountedInertia.length == 0, "computed inertia is fully accounted");
    check(combined.unaccounted.length == 1 && combined.unaccounted[0] == "RAIL-CUT", "unaccounted BOM extras");
    assembly.addBomItem({partNumber: "TUBE-MASS", description: "Tube", quantity: 1, material: "polyurethane"},
      2,
      Point(0.001, Vector(10, 0, 5)));
    final withTube = assembly.massProperties();
    near(withTube.mass, combined.mass + 0.002, "BOM extra mass uses quantity");
    check(withTube.unaccounted.length == 1 && withTube.unaccounted[0] == "RAIL-CUT",
      "mass-accounted BOM line is not unaccounted");

    final inner = MachineAssembly();
    inner.addComponent("a", block);
    inner.addComponent("b", block);
    inner.addMate("link", "fixed", "a", "right", "b", "origin");
    final outer = MachineAssembly();
    outer.include("unit", inner);
    near(outer.massProperties().mass, inner.massProperties().mass, "included assembly mass", 1e-9);
    near(outer.massProperties().centreOfMass.x,
      inner.massProperties().centreOfMass.x,
      "included assembly centre of mass");
    final outerInertia = outer.massProperties().inertia ?? throw "including assembly has no inertia";
    final innerInertia = inner.massProperties().inertia ?? throw "included assembly has no inertia";
    near(outerInertia.yy, innerInertia.yy, "included assembly inertia");
    inner.addComponent("late", block);
    check(outer.subassemblies()[0].assembly.components().length == 2, "include keeps a snapshot of the source builder");

    final moving = MachineAssembly();
    moving.addComponent("a", block);
    moving.addComponent("b", block);
    moving.addMateOnAxis("slide", "prismatic", "a", "origin", "b", "origin",
      {axis: AssemblyVector(1, 0, 0), value: 20});
    final model = AssemblyModel();
    moving.addTo(model, "");
    final state = model.initialState();
    state.setJoint("slide", 30);
    near(moving.massProperties(state).centreOfMass.x, 15, "configured moving centre of mass");
    final movingInertia = moving.massProperties(state).inertia ?? throw "moving assembly has no inertia";
    near(movingInertia.yy, 1.305, "configured moving inertia", 1e-8);
    final tubeItem:BomItem = {partNumber: "MOVING-TUBE", description: "Tube", quantity: 1, material: "polyurethane"};
    moving.addBomItem(tubeItem, 1, Attached(0.001, "b", Vector(0, 0, 0)));
    moving.addBomItem({partNumber: "FIXED-TUBE", description: "Fixed tube", quantity: 1, material: "polyurethane"},
      1,
      Point(0.001, Vector(0, 0, 0)));
    final at30 = moving.massProperties(state);
    state.setJoint("slide", 40);
    final at40 = moving.massProperties(state);
    near(at40.centreOfMass.x - at30.centreOfMass.x,
      10 * (block.massProperties().mass + 0.001) / at40.mass,
      "moving member and attached tube shift centre of mass",
      1e-9);
    throws(() -> moving.addBomItem(tubeItem, 1, Attached(0.001, "missing", Vector())), "Unknown assembly member");
    final offsetInner = MachineAssembly();
    offsetInner.addComponent("part", block);
    offsetInner.addBomItem(tubeItem, 1, Attached(0.001, "part", Vector(2, 0, 0)));
    final offsetOuter = MachineAssembly();
    offsetOuter.include("unit", offsetInner, AssemblyFrame(50, 0, 0, 0, 0, 0, 1));
    near(offsetOuter.massProperties().centreOfMass.x,
      50 + (0.001 * 2) / (block.massProperties().mass + 0.001),
      "included attached mass follows include pose");

    final missing = MachineAssembly();
    missing.addComponent("declared", MassTestBlock(0.5));
    final incomplete = missing.massProperties();
    check(incomplete.inertia == null && incomplete.unaccountedInertia[0] == "declared",
      "declared mass reports missing inertia");
    final rotated = MachineAssembly();
    rotated.addComponent("declared",
      MassTestBlock(1, true),
      AssemblyFrame(0, 0, 0, 0, 0, Math.sqrt(0.5), Math.sqrt(0.5)));
    final rotatedInertia = rotated.massProperties().inertia ?? throw "rotated declared mass has no inertia";
    near(rotatedInertia.xx, 3, "declared tensor rotates into assembly frame");
    near(rotatedInertia.yy, 2, "declared tensor y moment rotates into assembly frame");
  }

  public static function ports():Void {
    final path = InstancePath.of("robot/tool/cup");
    check(path.segments().join(",") == "robot,tool,cup" && path.parent() == "robot/tool",
      "instance path exposes segments and parent");
    throws(() -> InstancePath.segment("bad/name"), "cannot contain");
    final pathAssembly = MachineAssembly();
    pathAssembly.group("Test");
    throws(() -> pathAssembly.addComponent("bad/name", MassTestBlock()), "cannot contain");
    check(PortInterfaces.compatible(PushIn(6),
      PushIn(6)) && !PortInterfaces.compatible(PushIn(6), PushIn(8)) && PortInterfaces.compatible(Plug("M12", 4),
      Plug("M12", 4)) && !PortInterfaces.compatible(Plug("M12", 4),
      Plug("M12", 5)) && PortInterfaces.compatible(Thread("G1/8-M"),
      Thread("G1/8-F")),
      "port interfaces compare by value with thread mating rules");

    final changer = PortTestComponent("CHANGER");
    changer.defineConnector("airFace");
    changer.definePort("robotAir", Pneumatic, Consumer, PushIn(6), false, "airFace");
    changer.definePort("toolAir", Pneumatic, Passive, PushIn(6));
    changer.defineBridge("robotAir", "toolAir");
    check(changer.ports().length == 2 && changer.bridges().length == 1, "component ports and bridge are available");
    throws(() -> changer.definePort("robotAir", Pneumatic, Supply, Unspecified), "Duplicate port");
    throws(() -> changer.definePort("badTube", Pneumatic, Supply, PushIn(0)), "Invalid port interface");
    throws(() -> changer.definePort("bad", Pneumatic, Supply, Unspecified, false, "missing"), "Missing connector");
    throws(() -> changer.defineBridge("robotAir", "missing"), "Missing port");
    final wrongBridge = PortTestComponent("BRIDGE");
    wrongBridge.definePort("air", Pneumatic, Consumer, Unspecified);
    wrongBridge.definePort("vacuum", Vacuum, Supply, Unspecified);
    throws(() -> wrongBridge.defineBridge("air", "vacuum"), "same kind");
    final supplyInlet = PortTestComponent("SUPPLY-INLET");
    supplyInlet.definePort("in", Pneumatic, Supply, Unspecified);
    supplyInlet.definePort("out", Pneumatic, Passive, Unspecified);
    throws(() -> supplyInlet.defineBridge("in", "out"), "Supply inlet");

    final manifold = PortTestComponent("MANIFOLD");
    manifold.definePort("in", Pneumatic, Passive, PushIn(6));
    manifold.definePort("out", Pneumatic, Passive, PushIn(6));
    manifold.defineBridge("in", "out");
    final generator = PortTestComponent("GENERATOR");
    generator.definePort("air", Pneumatic, Consumer, PushIn(6), true);
    generator.definePort("vacuum", Vacuum, Supply, PushIn(6));
    generator.defineConversion("air", "vacuum");
    final cup = PortTestComponent("CUP");
    cup.definePort("vacuum", Vacuum, Consumer, PushIn(6), true);

    final tool = MachineAssembly();
    tool.group("Vacuum tool");
    tool.addComponent("changer", changer);
    tool.addComponent("manifold", manifold);
    tool.addComponent("generator", generator);
    tool.addComponent("cup", cup);
    throws(() -> tool.connectPorts("missing", "none", "air", "cup", "vacuum"), "Unknown assembly member");
    throws(() -> tool.connectPorts("missing", "changer", "none", "cup", "vacuum"), "Unknown port");
    throws(() -> tool.exposePort("bad", "cup", "none"), "Unknown port");
    tool.connectPorts("supply",
      "changer",
      "toolAir",
      "manifold",
      "in",
      {partNumber: "TUBE-6", description: "6 mm tube", quantity: 1, material: "polyurethane"},
      Attached(0.001, "changer", Vector(0, 0, 0)));
    tool.connectPorts("air", "manifold", "out", "generator", "air");
    tool.connectPorts("vacuum", "generator", "vacuum", "cup", "vacuum");
    tool.exposePort("robotAir", "changer", "robotAir");
    final toolProblems = tool.validate();
    check(toolProblems.length == 0, "compatible service path validates: " + '${toolProblems.slice(0, 3)}');
    check(tool.billOfMaterials().quantity("TUBE-6") == 1, "connection line reaches BOM");
    final source = tool.upstream("cup", "vacuum");
    check(source.port.instanceId == "changer" && source.port.portName == "robotAir" && source.external,
      "cup vacuum traces through generator, manifold, and changer bridge");
    final model = AssemblyModel();
    tool.addTo(model, "tool");
    check(model.definition().joints.length == 0, "port connections are not CAD mates");
    final station = MachineAssembly();
    station.group("Test");
    station.includeAsGroup("Included tool", "tool", tool);
    check(station.portNames().length == 0, "included ports are not automatically public");
    throws(() -> station.port("tool/robotAir"), "Missing assembly port");
    final top = MachineAssembly();
    top.group("Test");
    top.includeAsGroup("Included station", "station", station);
    check(top.portNames().length == 0, "unexposed ports stay private across three levels");
    station.exposePort("airSupply", "tool/changer", "robotAir");
    check(station.port("airSupply").instanceId == "tool/changer", "port can be re-exposed under a new name");
    check(top.portNames().length == 0, "a containing assembly does not inherit exposed ports");
    final includedSource = station.upstream("tool/cup", "vacuum");
    check(includedSource.port.instanceId == "tool/changer"
      && includedSource.port.portName == "robotAir" && includedSource.external,
      "included service path retains its source");
    check(station.billOfMaterials().quantity("TUBE-6") == 1, "included line is counted once");
    final vacuumSource = PortTestComponent("VACUUM-SOURCE");
    vacuumSource.definePort("vacuum", Vacuum, Supply, PushIn(6));
    final reversed = MachineAssembly();
    reversed.group("Test");
    reversed.addComponent("generator", vacuumSource);
    reversed.addComponent("cup", cup);
    reversed.connectPorts("reverse", "cup", "vacuum", "generator", "vacuum");
    check(reversed.upstream("cup", "vacuum").port.instanceId == "generator",
      "consumer-first connection traces to its supply");
    final unfinished = MachineAssembly();
    unfinished.group("Test");
    unfinished.addComponent("source", vacuumSource);
    unfinished.addComponent("cup", cup);
    unfinished.addComponent("gripper", generator);
    unfinished.connectPorts("vacuum", "source", "vacuum", "cup", "vacuum");
    check(unfinished.upstream("cup", "vacuum").port.instanceId == "source",
      "upstream works while another required input is unconnected");
    throws(() -> unfinished.validate(), "Required consumer port");
    final incompleteTool = MachineAssembly();
    incompleteTool.group("Vacuum tool");
    incompleteTool.addComponent("cup", cup);
    incompleteTool.exposePort("vacuum", "cup", "vacuum");
    final parent = MachineAssembly();
    parent.group("Test");
    parent.includeAsGroup("Tool", "tool", incompleteTool);
    check(parent.portNames().length == 0, "included required input is private until re-exposed");
    throws(() -> parent.validate(), "Required consumer port");
    parent.exposePort("tool/vacuum", "tool/cup", "vacuum");
    check(parent.validate().length == 0, "parent must explicitly re-expose an included required input");
    final connectedParent = MachineAssembly();
    connectedParent.group("Test");
    connectedParent.includeAsGroup("Included tool", "tool", incompleteTool);
    connectedParent.addComponent("source", vacuumSource);
    connectedParent.connectPorts("feed", "tool/cup", "vacuum", "source", "vacuum");
    check(connectedParent.validate().length == 0, "parent can connect an included required input directly");
    final unwired = MachineAssembly();
    unwired.group("Test");
    unwired.addComponent("cup", cup);
    unwired.addTo(AssemblyModel(), "");
    unwired.massProperties();
    throws(() -> unwired.validate(), "Required consumer port");
    final unrelated = PortTestComponent("UNRELATED");
    unrelated.definePort("power", ElectricalPower, Consumer, Unspecified, true);
    unrelated.definePort("air", Pneumatic, Supply, Unspecified);
    final power = PortTestComponent("POWER");
    power.definePort("output", ElectricalPower, Supply, Unspecified);
    final misleading = MachineAssembly();
    misleading.group("Test");
    misleading.addComponent("device", unrelated);
    misleading.addComponent("power", power);
    misleading.connectPorts("feed", "power", "output", "device", "power");
    check(misleading.upstream("device", "air").port.instanceId == "device",
      "upstream does not infer service conversion from unrelated power");

    final diagnosticsAssembly = MachineAssembly();

    diagnosticsAssembly.group("Test");
    diagnosticsAssembly.addComponent("cupA", cup);
    diagnosticsAssembly.addComponent("cupB", cup);
    final diagnosticsSource = PortTestComponent("DIAGNOSTICS-SOURCE");
    diagnosticsSource.definePort("air", Pneumatic, Supply, PushIn(6));
    diagnosticsAssembly.addComponent("source", diagnosticsSource);
    diagnosticsAssembly.connectPorts("bad-kind", "source", "air", "cupA", "vacuum");
    final findings = diagnosticsAssembly.check().items;
    check(findings.length == 2 && findings[0].code == "port.kind-mismatch" && findings[0].subject == "bad-kind"
      && findings[1].code == "port.required-unconnected" && findings[1].subject == "cupB/vacuum",
      "diagnostics collect independent connection and required-port faults");
    throws(() -> diagnosticsAssembly.validate(), "mismatched kinds");
    final structure = MachineAssembly();
    structure.group("Test");
    structure.addComponent("root", MassTestBlock());
    structure.addComponent("child", MassTestBlock());
    structure.addMate("first", "fixed", "root", "right", "child", "origin");
    structure.addMate("second", "fixed", "root", "origin", "child", "right");
    structure.addCoupling("missing-joints", "absent-a", "absent-b", 1);
    final structuralFindings = structure.check().items;
    check(structuralFindings.length == 2 && structuralFindings[0].code == "assembly.multiple-parents"
      && structuralFindings[0].subject == "child" && structuralFindings[1].code == "assembly.missing-coupling-joint"
      && structuralFindings[1].subject == "missing-joints",
      "diagnostics collect independent structural faults");
    throws(() -> structure.validateStructure(), "two parent joints");

    final unconnected = MachineAssembly();

    unconnected.group("Test");
    unconnected.addComponent("cup", cup);
    throws(() -> unconnected.validate(), "Required consumer port");
    unconnected.exposePort("vacuum", "cup", "vacuum");
    check(unconnected.validate().length == 0, "exposed consumer can be supplied by parent assembly");

    final badKind = MachineAssembly();

    badKind.group("Test");
    badKind.addComponent("changer", changer);
    badKind.addComponent("cup", cup);
    badKind.connectPorts("wrong", "changer", "toolAir", "cup", "vacuum");
    throws(() -> badKind.validate(), "mismatched kinds");
    badKind.addComponent("source", vacuumSource);
    badKind.addComponent("otherCup", cup);
    badKind.connectPorts("valid", "source", "vacuum", "otherCup", "vacuum");
    throws(() -> badKind.upstream("otherCup", "vacuum"), "mismatched kinds");
    final supplier = PortTestComponent("SUPPLIER");
    supplier.definePort("air", Pneumatic, Supply, PushIn(6));
    final doubleSupply = MachineAssembly();
    doubleSupply.group("Test");
    doubleSupply.addComponent("a", supplier);
    doubleSupply.addComponent("b", supplier);
    doubleSupply.connectPorts("wrong", "a", "air", "b", "air");
    throws(() -> doubleSupply.validate(), "incompatible roles");
    final consumer = PortTestComponent("CONSUMER");
    consumer.definePort("air", Pneumatic, Consumer, PushIn(6));
    final doubleConsumer = MachineAssembly();
    doubleConsumer.group("Test");
    doubleConsumer.addComponent("a", consumer);
    doubleConsumer.addComponent("b", consumer);
    doubleConsumer.connectPorts("wrong", "a", "air", "b", "air");
    throws(() -> doubleConsumer.validate(), "incompatible roles");
    final threaded = PortTestComponent("THREADED");
    threaded.definePort("air", Pneumatic, Consumer, Thread("G1/8"));
    final mismatch = MachineAssembly();
    mismatch.group("Test");
    mismatch.addComponent("a", supplier);
    mismatch.addComponent("b", threaded);
    mismatch.connectPorts("adapter-needed", "a", "air", "b", "air");
    mismatch.validateStructure();
    throws(() -> mismatch.validate(), "mismatched interfaces");
    final branch = MachineAssembly();
    branch.group("Test");
    branch.addComponent("a", supplier);
    branch.addComponent("b", consumer);
    branch.addComponent("c", consumer);
    branch.connectPorts("first", "a", "air", "b", "air");
    branch.connectPorts("second", "a", "air", "c", "air");
    throws(() -> branch.validate(), "more than once");
  }

  public static function assembly():Void {
    assemblyValidation();
    final example = MotorShaftBearings();
    check(example.screw.designation == "ISO4762-M3x10", "selected mount screw");
    final plate = example.plate.geometry();
    solid(plate, "motor plate");
    near(plate.volume(), 62.3 * 62.3 * 6 - Math.PI * (11.1 * 11.1 + 4 * 1.7 * 1.7) * 6, "plate volume");
    plate.close();
    for (entry in example.components()) {
      final part = entry.component.geometry(Envelope);
      check(part.valid(), '${entry.id} envelope is invalid');
      part.close();
    }

    final model = example.assembly();
    final definition = model.definition("motor-shaft-bearings");
    check(definition.joints.length == 10, "assembly joint count");
    final state = model.initialState("motor-shaft-bearings");
    near(state.worldConnector("plate", "bolt2").z, 6, "plate top");
    final head = state.worldConnector("screw2", "head");
    near(head.x, -15.5, "screw head x");
    near(head.y, 15.5, "screw head y");
    near(head.z, 6, "screw head seat");
    near(state.worldConnector("screw2", "tip").z, -4, "screw engagement");
    near(state.worldConnector("bearingA", "front").z, 34, "first bearing");
    near(state.worldConnector("bearingB", "back").z, 74, "second bearing");

    state.setJoint("coupling", Math.PI / 3);
    state.forwardKinematics();
    for (id in ["bearingA", "bearingB"]) {
      final axis = state.worldConnector(id, "axis");
      near(axis.x, 0, '$id stays on the motor axis x', 1e-9);
      near(axis.y, 0, '$id stays on the motor axis y', 1e-9);
    }
    final turned = state.worldPose("bearingA");
    near(2 * Math.atan2(turned.qz, turned.qw), Math.PI / 3, "bearing turns with the shaft");
    near(state.worldConnector("screw2", "head").x, -15.5, "screws do not rotate");

    final lines = example.bom().lines();
    check(lines.length == 7, "BOM line count");
    final bom = example.bom();
    check(bom.quantity("ISO4762-M3x10") == 4, "screw quantity");
    check(bom.quantity("608-2Z") == 2, "bearing quantity");
    check(bom.quantity("17HS19-1684S1") == 1, "motor quantity");
    check(bom.quantity("DIN6885-B-2x2x6") == 1, "key quantity");
    check(bom.quantity("DIN471-8") == 1, "ring quantity");
    final duplicate = Bom();
    duplicate.add({partNumber: "X", description: "a", quantity: 1, material: null});
    throws(() -> duplicate.add({partNumber: "X", description: "b", quantity: 1, material: null}), "conflicting");
  }

  static function assemblyValidation():Void {
    final bearing = DeepGrooveBearing.metric("608");
    final invalid = MachineAssembly();
    invalid.addComponent("a", bearing);
    throws(() -> invalid.addMate("x", "fixed", "missing", "axis", "a", "axis"), "Unknown assembly member");
    throws(() -> invalid.addMate("x", "fixed", "a", "missing", "a", "axis"), "Unknown connector");
    throws(() -> invalid.exposeConnector("x", "a", "missing"), "Unknown connector");
    invalid.addComponent("b", bearing);
    throws(() -> invalid.addMate("x", "invalid", "a", "axis", "b", "axis"), "Unsupported assembly joint");
    invalid.addMate("first", "fixed", "a", "axis", "b", "axis");
    throws(() -> invalid.addMate("first", "fixed", "a", "axis", "b", "axis"), "Duplicate assembly operation");
    invalid.addComponent("c", bearing);
    invalid.addMate("second", "fixed", "c", "axis", "b", "axis");
    throws(() -> invalid.validate(), "two parent joints");

    final cycle = MachineAssembly();
    cycle.addComponent("a", bearing);
    cycle.addComponent("b", bearing);
    cycle.addMate("ab", "fixed", "a", "axis", "b", "axis");
    cycle.addMate("ba", "fixed", "b", "axis", "a", "axis");
    throws(() -> cycle.validate(), "cycle");
    throws(() -> MachineAssembly().include("nested", cycle), "cycle");

    final coupling = MachineAssembly();
    coupling.addComponent("a", bearing);
    coupling.addComponent("b", bearing);
    coupling.addMate("ab", "fixed", "a", "axis", "b", "axis");
    coupling.addCoupling("drive", "ab", "missing", 1);
    throws(() -> coupling.validate(), "missing joint");

    final inner = MachineAssembly();
    inner.addComponent("a", bearing);
    inner.addComponent("b", bearing);
    inner.addMate("ab", "fixed", "a", "axis", "b", "axis");
    inner.validate();
    final outer = MachineAssembly();
    outer.include("unit", inner);
    outer.validate();
    throws(() -> outer.include("unit", inner), "Duplicate included assembly");
    check(outer.subassemblies().length == 1 && outer.subassemblies()[0].id == "unit"
      && outer.subassemblies()[0].assembly != inner && outer.subassemblies()[0].assembly.components().length == 2,
      "included assembly keeps an identified snapshot");
    final model = AssemblyModel();
    outer.addTo(model, "");
    check(model.definition().joints.length == 1, "included joint is prefixed and valid");
  }

  /** Occurrences sharing one scene definition keep all of their connectors; a clash is refused. */
  public static function assemblyPreviewSharing():Void {
    function model(frameB:AssemblyFrame):materia.assembly.AssemblyDefinition {
      final assembly = AssemblyModel("mm");
      assembly.add("a");
      assembly.connector("a", "shared", AssemblyFrames.axial(0, 0, 0));
      assembly.connector("a", "onlyA", AssemblyFrames.axial(1, 0, 0));
      assembly.add("b");
      assembly.connector("b", "shared", frameB);
      assembly.connector("b", "onlyB", AssemblyFrames.axial(2, 0, 0));
      return assembly.definition("sharing");
    }
    final merged = model(AssemblyFrames.axial(0, 0, 0));
    AssemblyPreview.shareDefinitions(merged, ["b" => "a"]);
    check(merged.definitions.length == 1, "shared occurrences keep one definition");
    final names = [for (connector in merged.definitions[0].connectors) connector.name];
    std.Comparison.sort(names);
    check(names.join(",") == "onlyA,onlyB,shared", 'shared definition carries every connector, got $names');
    check([for (occurrence in merged.occurrences) occurrence.definition].join(",") == "a,a", "both occurrences use it");
    throws(() -> AssemblyPreview.shareDefinitions(model(AssemblyFrames.axial(0, 0, 5)), ["b" => "a"]),
      'give connector "shared" different frames');
    final assembly = MachineAssembly();
    for (id in ["a", "b", "c"]) assembly.addComponent(id, MassTestBlock());
    assembly.addMemberConnector("a", "seat", AssemblyFrames.axial(0, 0, 10));
    assembly.addMemberConnector("b", "seat", AssemblyFrames.axial(0, 0, 20));
    assembly.addMemberConnector("c", "seat", AssemblyFrames.axial(0, 0, 20));
    final scene = SceneArtifact.decode(SceneArtifact.encode(AssemblyPreview.scene(assembly, "different-seats")));
    final saved = scene.assemblyDefinition ?? throw "shared preview has no assembly definition";
    check(scene.parts.length == 2 && saved.definitions.length == 2,
      "Automatic sharing splits incompatible seat frames while retaining compatible geometry sharing");
    final state = materia.cad.modeling.AssemblyState(saved, scene.assemblyState);
    near(state.worldConnector("a", "seat").z, 10, "First occurrence retains its own seat");
    near(state.worldConnector("b", "seat").z, 20, "Second occurrence retains its different seat");
    near(state.worldConnector("c", "seat").z, 20, "Compatible third occurrence shares the second definition");
  }
}

private class MassTestBlock extends MachineComponent {
  public function new(?declared:Float, withInertia:Bool = false) {
    super("TEST-BLOCK", "10 mm test block", "aluminium 6061", true);
    addConnector("origin", Mount, AssemblyFrames.identity());
    addConnector("right", Mount, AssemblyFrame(20, 0, 0, 0, 0, 0, 1));
    if (declared != null) {
      declareMass(declared,
        Vector(1, 2, 3),
        withInertia ? InertiaTensor(2, 0, 0, 3, 0, 4) : null);
    }
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return b.block(10, 10, 10);
}

private class MassTestTube extends MachineComponent {
  public function new() super("TEST-TUBE", "Rectangular test tube", "aluminium 6061", true);

  override public function geometry(detail:ComponentDetail = Preview):Part return RectTube(40, 20, 2).geometry(100);
}

private class MasslessTestPart extends MachineComponent {
  public function new() super("TEST-MASSLESS", "Massless test part", "steel", true);
}

private class PortTestComponent extends MachineComponent {
  public function new(name:String) super(name, name, "steel", true);
  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return b.block(1, 1, 1);

  public function definePort(name:String,
      kind:PortKind,
      role:PortRole,
      iface:PortInterface,
      required:Bool = false,
      ?connector:String):Void addPort({
        name: name,
        kind: kind,
        role: role,
        iface: iface,
        required: required,
        connector: connector
      });

  public function defineBridge(from:String, to:String):Void addBridge(from, to);
  public function defineConversion(from:String, to:String):Void addConversion(from, to);

  public function defineConnector(name:String):Void addConnector(name, Mount, AssemblyFrames.identity());
}
