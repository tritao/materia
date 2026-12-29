import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.machine.assembly.FlangeBearingAssembly;
import materia.machine.assembly.GearPair;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.Same;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.RobotFlange;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.structural.LinearAxis;
import materia.machine.testing.PickingStationFixture.PickingStationConfigFixture;
import materia.machine.testing.PickingStationFixture.StorageRackFixture;
import materia.machine.testing.PickingStationPartsFixture.PickingStationRecipesFixture;
import std.wire.JsonWire;

class MachineAssemblyDescriptionTests {
  public static function main():Void {
    if (std.process.Environment.variable("MACHINEKIT_BELT_ONLY") == "1") {
      MachineAssemblyTransmissionTests.beltReductions();
      BeltElasticityTests.run();
      println("Belt reduction and shared-span checks passed");
      return;
    }
    run();
  }

  /** `registry` rebuilds application recipes kept out of the default registry, such as the picking station's. */
  public static function roundTrip(assembly:MachineAssembly, label:String, massAvailable:Bool = true,
      ?registry:materia.machine.component.ComponentRegistry):Void {
    final rebuilt:MachineAssembly = (assembly is EndEffector) ? EndEffector.decode(assembly.encode(),
      registry) : MachineAssembly.decode(assembly.encode(),
      registry);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(rebuilt.describe())) {
      final before = assembly.encode();
      final after = rebuilt.encode();
      final beforeCursor = std.text.TextCursor(before);
      final afterCursor = std.text.TextCursor(after);
      var offset = 0;
      while (true) {
        final bc = beforeCursor.advance();
        final ac = afterCursor.advance();
        if (bc == null || ac == null || bc != ac) break;
        offset++;
      }
      for (_ in 0...160) {
        if (beforeCursor.advance() == null) break;
      }
      for (_ in 0...160) {
        if (afterCursor.advance() == null) break;
      }
      throw '$label description changed after round trip at $offset: '
        + before.slice(before.startIndex(), beforeCursor.index()) + ' versus '
        + after.slice(after.startIndex(), afterCursor.index());
    }
    final originalBom = assembly.billOfMaterials().lines();
    final rebuiltBom = rebuilt.billOfMaterials().lines();
    originalBom.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    rebuiltBom.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    if (!Same.bom(originalBom, rebuiltBom)) {
      throw '$label BOM changed after round trip: '
        + [for (line in originalBom) line.partNumber + "x"
        + line.quantity].join(",") + ' versus '
        + [for (line in rebuiltBom) line.partNumber + "x" + line.quantity].join(",");
    }
    final originalFindings = assembly.check().items;
    final rebuiltFindings = rebuilt.check().items;
    if (!Same.diagnostics(originalFindings, rebuiltFindings)) {
      final before = [for (item in originalFindings.slice(0, 3)) item.code + " " + item.subject].join("; ");
      final after = [for (item in rebuiltFindings.slice(0, 3)) item.code + " " + item.subject].join("; ");
      throw '$label diagnostics changed after round trip: ${originalFindings.length} [$before] versus ${rebuiltFindings.length} [$after]';
    }
    if (massAvailable) {
      final originalMass = assembly.massProperties();
      final restoredMass = rebuilt.massProperties();
      close(originalMass.mass, restoredMass.mass, '$label mass');
      close(originalMass.centreOfMass.x, restoredMass.centreOfMass.x, '$label mass centre x');
      close(originalMass.centreOfMass.y, restoredMass.centreOfMass.y, '$label mass centre y');
      close(originalMass.centreOfMass.z, restoredMass.centreOfMass.z, '$label mass centre z');
      if (!Same.strings(originalMass.unaccounted, restoredMass.unaccounted)
        || !Same.strings(originalMass.unaccountedInertia,
        restoredMass.unaccountedInertia)) {
        throw '$label mass accounting changed after round trip';
      }
      if ((originalMass.inertia
        == null) != (restoredMass.inertia == null)) {
        throw '$label inertia availability changed after round trip';
      }
      if (originalMass.inertia != null) {
        final first = requireInertia(originalMass.inertia);
        final second = requireInertia(restoredMass.inertia);
        close(first.xx, second.xx, '$label inertia xx');
        close(first.xy, second.xy, '$label inertia xy');
        close(first.xz, second.xz, '$label inertia xz');
        close(first.yy, second.yy, '$label inertia yy');
        close(first.yz, second.yz, '$label inertia yz');
        close(first.zz, second.zz, '$label inertia zz');
      }
    }
    final poses = assembly.solvedPoses();
    final restored = rebuilt.solvedPoses();
    for (member in assembly.components()) {
      if (JsonWire.encode(poses.get(member.id))
        != JsonWire.encode(restored.get(member.id))) {
        throw '$label pose changed for ${member.id}';
      }
    }
    if ((assembly is EndEffector)) {
      final originalPieces = materia.cadbridge.EndEffectorCollision.pieces(assembly);
      final rebuiltPieces = materia.cadbridge.EndEffectorCollision.pieces(cast(rebuilt, EndEffector));
      if (!Same.strings(collisionSignature(originalPieces),
        collisionSignature(rebuiltPieces))) {
        throw '$label collision pieces changed after round trip';
      }
    }
  }

  public static function collisionSignature(result:materia.cadbridge.EndEffectorCollision.EndEffectorCollisionResult):Array<String> {
    final signatures:Array<String> = [];
    for (piece in result.pieces) {
      final members = piece.memberIds.copy();
      std.Comparison.sort(members);
      final vertices:Array<String> = [];
      for (index in 0...(piece.vertices.length / 3).toInt()) {
        final at = index * 3;
        vertices.push('${Math.round(piece.vertices[at] * 1e7)}' + ","
          + '${Math.round(piece.vertices[at
          + 1] * 1e7)}' + ","
          + '${Math.round(piece.vertices[at + 2] * 1e7)}');
      }
      std.Comparison.sort(vertices);
      signatures.push(members.join(",") + ":" + vertices.join(";"));
    }
    std.Comparison.sort(signatures);
    return signatures;
  }

  public static function close(a:Float, b:Float,
      label:String):Void if (Math.abs(a - b) > 1e-7 * Math.max(1, Math.abs(a))) throw '$label changed: $a versus $b';

  static function requireInertia(value:Null<materia.cad.InertiaTensor>):materia.cad.InertiaTensor {
    if (value != null) return value;
    throw "Missing inertia";
  }

  public static function run():Void {
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final assembly = MachineAssembly();
    assembly.addComponent("first", RobotFlange(50));
    assembly.addComponent("second", RobotFlange(50));
    assembly.addMate("join", "fixed", "first", "face", "second", "face");
    assembly.exposeConnector("mount", "first", "face");
    assembly.addBomItem({partNumber: "EXTRA", description: "Unmodelled extra", quantity: 1, material: null});
    if (assembly.describe().mechanical.definitions.length
      != 1) {
      throw "Identical recipe parts should share a mechanical definition";
    }
    final detached = assembly.describe();
    final editableCopy = detached.mechanical;
    final firstOcc = editableCopy.occurrences[0];
    final fp = firstOcc.initialPose;
    editableCopy.occurrences[0] = {
      id: firstOcc.id,
      definition: firstOcc.definition,
      initialPose: AssemblyFrame(42, fp.y, fp.z, fp.qx, fp.qy, fp.qz, fp.qw),
      assembly: firstOcc.assembly,
      grounded: firstOcc.grounded,
      includePath: firstOcc.includePath,
      visible: firstOcc.visible
    };
    if (editableCopy.occurrences[0].initialPose.x != 42
      || assembly.describe().mechanical.occurrences[0].initialPose.x
      == 42) {
      throw "Description retained a mutable connector or pose from the builder";
    }
    final encoded = assembly.encode();
    final rebuilt = MachineAssembly.decode(encoded);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(rebuilt.describe()))
      throw "Machine assembly description changed after wire round trip";
    if (rebuilt.components().length != 2) throw "Machine assembly lost a member";
    if (rebuilt.connectorNames()[0] != "mount"
      || rebuilt.billOfMaterials().lines().length != 2) {
      throw "Machine assembly lost its exposure or BOM extra";
    }
    final flangePart = RobotFlange(50).bom.partNumber;
    final beforeEdit = rebuilt.billOfMaterials().quantity(flangePart);
    rebuilt.addComponent("third", RobotFlange(50));
    if (rebuilt.billOfMaterials().quantity(flangePart)
      != beforeEdit + 1) {
      throw "Editing a rebuilt assembly did not update its evaluated BOM";
    }
    nestedRoundTrip();
    MachineAssemblyDriveTests.tripSwitchRoundTrip();
    includedConnectorRuntime();
    suctionInterfaceRoundTrip();
    MachineAssemblyDocumentTests.documentRoundTrip();
    MachineAssemblyTransmissionTests.transmissionsFollowTheirParts();
    passiveRoundTrip();
    MachineAssemblyTransmissionTests.beltReductions();
    BeltElasticityTests.run();
    MachineAssemblyDriveTests.motorsDriveJoints();
    MachineAssemblyDriveTests.electricalSizing();
    nestedProcessDriveRoundTrip();
    MachineAssemblyTransmissionTests.transmissionsCarryAllowances();
    MachineAssemblyDocumentTests.changerDocumentRoundTrip();
    MachineAssemblyDocumentTests.fullEoatDocumentRoundTrip();
    MachineAssemblyDocumentTests.documentEditsAndUndo();
    MachineAssemblyDocumentTests.recipeAssemblyReconcile();
    mechanicalRecords();
    libraryRoundTrips();
    EndEffectorSetTests.run();
    ComponentContractTests.massProperties();
    ComponentContractTests.ports();
    RecipeContractTests.run();
  }

  static function nestedProcessDriveRoundTrip():Void {
    final spindle = MachineAssembly();
    spindle.addComponent("base", RobotFlange(50));
    spindle.addComponent("servo", materia.machine.motion.ServoMotor.model("GENERIC-SERVO-400W"));
    spindle.addComponent("driver",
      MotorDriver("GENERIC-AC-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(10)));
    spindle.addComponent("supply",
      materia.machine.motion.PowerSupply(materia.machine.control.power.DcVoltage(310),
      materia.machine.control.power.DcCurrent(10),
      1,
      120,
      60,
      30,
      2000));
    spindle.connectPorts("servo-power", "supply", "power1", "driver", "power");
    spindle.addMateOnAxis("turn", "continuous", "base", "face", "servo", "shaftAxis", {axis: AssemblyVector(0, 1, 0)});
    spindle.addMotor("spindle",
      "turn",
      "servo",
      "driver",
      0.5,
      {
        processVelocity: {
          speedChannel: "spindle.speed",
          directionChannel: "spindle.direction",
          radiansPerSpeedUnit: 1.0
        }
      });
    final outer = MachineAssembly();
    outer.include("mill", spindle);
    final restored = MachineAssembly.decode(outer.encode());
    final motors = restored.derived().motors;
    if (motors == null
      || motors.length != 1 || motors[0].actuator != "mill/spindle") {
      throw "A nested rebuild dropped its spindle motor";
    }
    final binding = motors[0].processVelocity;
    if (binding == null
      || binding.speedChannel != "mill/spindle.speed") {
      throw "A nested rebuild dropped its spindle velocity drive";
    }
    final two = MachineAssembly();
    two.include("first", spindle);
    two.include("second", spindle);
    final pair = MachineAssembly.decode(two.encode()).derived().motors;
    if (pair == null || pair.length != 2) throw "Two included mills lost their motors";
    final firstDrive = pair[0].processVelocity;
    final secondDrive = pair[1].processVelocity;
    if (firstDrive == null || secondDrive == null || firstDrive.speedChannel != "first/spindle.speed"
      || secondDrive.speedChannel != "second/spindle.speed" || firstDrive.directionChannel
      == secondDrive.directionChannel) {
      throw "Two included mills lost their distinct process channels";
    }
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, outer);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final fromDocument = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    final savedMotors = fromDocument.derived().motors;
    if (savedMotors == null || savedMotors.length != 1
      || savedMotors[0].processVelocity == null) {
      throw "A saved nested assembly dropped its spindle velocity drive";
    }
    reopened.close();
    document.close();
  }

  static function includedConnectorRuntime():Void {
    final inner = MachineAssembly();
    inner.addComponent("part", RobotFlange(50));
    final outer = MachineAssembly();
    outer.addComponent("base", RobotFlange(50));
    outer.include("unit", inner);
    outer.addMemberConnector("unit/part", "outerMount", AssemblyFrames.identity());
    outer.addMate("attach", "fixed", "base", "face", "unit/part", "outerMount");
    if (outer.solvedPoses().get("unit/part") == null) throw "Outer connector was lost during pose solve";
    if (outer.massProperties().mass <= 0) throw "Outer connector was lost during mass solve";
    final restored = MachineAssembly.decode(outer.encode());
    if (JsonWire.encode(outer.solvedPoses().get("unit/part")) != JsonWire.encode(restored.solvedPoses()
      .get("unit/part"))) {
      throw "Outer connector was lost during nested round trip";
    }
    if (restored.subassemblies().length != 1
      || restored.subassemblies()[0].id != "unit") {
      throw "Included builder was not restored";
    }
  }

  static function suctionInterfaceRoundTrip():Void {
    final assembly = MachineAssembly();
    assembly.addComponent("cup", SuctionCup(20, 10, null, null, PushIn(4)));
    final rebuilt = MachineAssembly.decode(assembly.encode());
    switch rebuilt.components()[0].component.port("vacuum").iface {
      case PushIn(size):
        if (size != 4) throw "Suction cup port diameter changed";
      case _:
        throw "Suction cup port interface changed";
    }
  }

  static function nestedRoundTrip():Void {
    final inner = MachineAssembly();
    inner.addComponent("first", RobotFlange(50));
    inner.addComponent("second", RobotFlange(50));
    inner.addMate("join", "fixed", "first", "face", "second", "face");
    inner.addConstraint("closure", "fixed", "first", "face", "second", "face", 0.2);
    inner.exposeConnector("mount", "first", "face");
    final middle = MachineAssembly();
    middle.include("pair", inner);
    middle.exposeConnector("mount", "pair/first", "face");
    final outer = MachineAssembly();
    outer.addComponent("base", RobotFlange(50));
    outer.include("unit", middle);
    outer.addMate("attach", "fixed", "base", "face", "unit/pair/first", "face");
    outer.exposeConnector("tip", "unit/pair/second", "face");
    final description = outer.describe();
    if (description.mechanical.assemblies == null || description.mechanical.assemblies.length
      != 2) {
      throw "Included assemblies were not preserved as nested definitions";
    }
    if (description.mechanical.occurrences.length
      != 2) {
      throw "Included members were not grouped into an assembly occurrence";
    }
    final flat = AssemblyDefinitionFlattener.flatten(description.mechanical);
    if (flat.occurrences.length != outer.components().length
      || flat.joints.length != 3) {
      throw "Nested assembly did not flatten to the original members and joints";
    }
    final expected = ["base", "unit/pair/first", "unit/pair/second"];
    for (index in 0...expected.length) {
      if (flat.occurrences[index].id
        != expected[index]) {
        throw 'Nested member path changed at $index';
      }
    }
    final jointById = Map<String, materia.assembly.AssemblyDefinition.KinematicJoint>();
    for (joint in flat.joints) jointById.set(joint.id, joint);
    final nestedClosure = jointById.get("unit/pair/closure");
    if (!jointById.exists("unit/pair/join") || nestedClosure == null || nestedClosure.closureTolerance != 0.2
      || !jointById.exists("attach")) {
      throw "Nested joint paths changed during flattening";
    }
    roundTrip(outer, "nested assembly");
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, outer);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final restored = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    if (JsonWire.encode(outer.describe()) != JsonWire.encode(restored.describe()))
      throw "Nested MachineKit assembly changed after document round trip";
    var nestedInstance:Null<InstanceElement> = null;
    for (element in reopened.allElements()) {
      if (element.kind == "instance") {
        final instance = cast(element, InstanceElement);
        if (reopened.definition(instance.definitionId).recipe
          == materia.cad.parametric.AssemblyMemberEvaluator.NESTED_RECIPE
          && instance.name == "unit") {
          nestedInstance = instance;
        }
      }
    }
    if (nestedInstance == null) throw "Nested assembly is not a document instance";
    final nestedShape = reopened.definitionOutput(nestedInstance, "body");
    if (nestedShape.volume() <= 1) throw "Nested assembly retained placeholder geometry";
    reopened.close();
    document.close();
  }

  /** A drive's allowances: a screw's critical speed, its nut's backlash and drag, a belt's stiffness. */
  static function passiveRoundTrip():Void {
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      final model = AssemblyModel();
      machine.addTo(model, "");
      return model.definition("passive");
    }
    final inner = MachineAssembly();
    inner.addComponent("base", RobotFlange(50));
    inner.addComponent("finger", RobotFlange(50));
    inner.addMate("hinge", "revolute", "base", "face", "finger", "face");
    inner.setPassive("hinge");
    if (definition(inner).joints[0].passive != true) throw "Machine assembly lost passive joint ownership";

    final outer = MachineAssembly();
    outer.include("gauge", inner);
    final rebuilt = MachineAssembly.decode(outer.encode());
    final flattened = definition(rebuilt);
    if (flattened.joints.length != 1 || flattened.joints[0].id != "gauge/hinge" || flattened.joints[0].passive
      != true) {
      throw "Included passive joint did not survive machine assembly round trip";
    }
    if (definition(rebuilt.subassemblies()[0].assembly).joints[0].passive
      != true) {
      throw "Nested machine assembly lost its passive joint";
    }
  }

  static function mechanicalRecords():Void {
    final assembly = MachineAssembly();
    for (id in ["a", "b", "c"]) assembly.addComponent(id, RobotFlange(50));
    assembly.addMateOnAxis("second", "prismatic", "b", "face", "c", "face", {axis: AssemblyVector(0, 1, 0)});
    assembly.addMateOnAxis("first", "prismatic", "a", "face", "b", "face", {axis: AssemblyVector(0, 1, 0)});
    assembly.addCoupling("linked", "first", "second", 2);
    final definition = assembly.describe().mechanical;
    final defCouplings = definition.couplings;
    if (defCouplings == null || definition.joints.length != 2 || definition.joints[0].id != "first"
      || definition.joints[1].id != "second"
      || defCouplings[0].id != "linked") {
      throw "Builder did not retain authored mechanical records";
    }
    final model = AssemblyModel();
    assembly.addTo(model, "");
    final modelState = model.initialState();
    final savedState = AssemblyState(definition);
    modelState.setJoint("first", 5);
    savedState.setJoint("first", 5);
    for (id in ["a", "b", "c"]) {
      if (JsonWire.encode(modelState.worldPose(id))
        != JsonWire.encode(savedState.worldPose(id))) {
        throw 'Saved definition changed the pose of "$id"';
      }
    }
    assembly.addMate("extra", "fixed", "a", "face", "c", "face");
    var found = false;
    for (item in assembly.check().items) {
      if (item.code == "assembly.multiple-parents"
        && item.subject == "c") {
        found = true;
      }
    }
    if (!found) throw "Direct mechanical records lost the multiple-parent diagnostic";
    final closure = MachineAssembly();
    closure.addComponent("root", RobotFlange(50));
    closure.addComponent("offset", RobotFlange(50), AssemblyFrames.translation(10, 0, 0));
    closure.addConstraint("check", "fixed", "root", "face", "offset", "face", 0.1);
    if (!rejectsClosure(closure) || closure.describe().mechanical.joints[0].closureTolerance != 0.1
      || !rejectsClosure(MachineAssembly.decode(closure.encode()))) {
      throw "Saved definition lost closure tolerance";
    }
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, closure);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final restored = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    if (restored.describe().mechanical.joints[0].closureTolerance != 0.1
      || !rejectsClosure(restored)) {
      throw "Document lost closure tolerance";
    }
    reopened.close();
    document.close();
    final defaultClosure = MachineAssembly();
    defaultClosure.addComponent("a", RobotFlange(50));
    defaultClosure.addComponent("b", RobotFlange(50), AssemblyFrames.translation(0.002, 0, 0));
    defaultClosure.addConstraint("default", "fixed", "a", "face", "b", "face");
    if (defaultClosure.describe().mechanical.joints[0].closureTolerance != null
      || !rejectsClosure(defaultClosure)) {
      throw "Default closure tolerance was stored or not checked";
    }
    final metreModel = AssemblyModel("m");
    metreModel.add("a");
    metreModel.add("b", AssemblyFrames.translation(0.000002, 0, 0));
    metreModel.connector("a", "point", AssemblyFrames.identity());
    metreModel.connector("b", "point", AssemblyFrames.identity());
    metreModel.constrain("default", "fixed", "a", "point", "b", "point");
    if (metreModel.definition().joints[0].closureTolerance
      != null) {
      throw "AssemblyModel stored its default closure tolerance";
    }
    var metreRejected = false;
    try metreModel.solve() catch (error:Exception) metreRejected = error.message.contains("separated connectors");
    if (!metreRejected) throw "Metre closure did not use the length-unit default";
  }

  static function rejectsClosure(assembly:MachineAssembly):Bool {
    try assembly.solvedPoses() catch (error:Exception) return error.message.contains("separated connectors");
    return false;
  }

  static function libraryRoundTrips():Void {
    roundTrip(GearPair.mesh(SpurGear(2, 18, 12), SpurGear(2, 20, 12)), "gear pair");
    roundTrip(FlangeBearingAssembly(DeepGrooveBearing.metric("6204")), "flange bearing");
    roundTrip(LinearAxis(), "linear axis", registry: materia.machine.structural.StructuralComponents.registry());
    if (LinearAxis().massProperties().unaccounted.length != 0) throw "Linear axis has unaccounted rail mass";
    roundTrip(StorageRackFixture(PickingStationConfigFixture.defaults()), "storage rack",
      registry: PickingStationRecipesFixture.registry());
    roundTrip(eoat.SchmalzEndEffectorExample.build(), "Schmalz end effector");
    final eoatSet = eoat.EndEffectorExample.build();
    roundTrip(eoatSet.configuration("short"), "EOAT short configuration");
    roundTrip(eoatSet.configuration("long"), "EOAT long configuration");
  }
}
