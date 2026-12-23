import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.wire.WireFailure;
import std.wire.JsonWire;
import machinekit.component.Same;
import machinekit.motion.MotorDriver;
import machinekit.assembly.AllowanceEdit;
import std.Equality;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyDefinitionFlattener;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.InstanceElement;
import machinekit.document.MachineAssemblyDocuments;
import machinekit.fluid.FluidManifold;
import machinekit.pneumatic.VacuumGenerator;
import machinekit.pneumatic.SuctionCup;
import machinekit.component.PortInterface;
import materia.assembly.AssemblyFrames;
import machinekit.robotics.EndEffector;
import machinekit.robotics.EndEffectorSet;
import machinekit.robotics.BayonetChangerMaster;
import machinekit.robotics.BayonetChangerTool;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.transmission.GearPair;
import machinekit.transmission.SpurGear;
import machinekit.assembly.FlangeBearingAssembly;
import machinekit.standard.DeepGrooveBearing;
import machinekit.assembly.LinearAxis;
import machinekit.assembly.Transmission;
import machinekit.assembly.Sense;
import machinekit.motion.ScrewSupport;
import machinekit.transmission.TimingBelt;
import machinekit.motion.NemaStepper;
import machinekit.assembly.MachineAssemblyDescription;
import machinekit.assembly.MachineAssemblyDescription.MemberSource;
import machinekit.assembly.MachineAssemblyDescription.SavedValue;
import machinekit.motion.LeadScrew;
import machinekit.motion.LeadScrewNut;
import machinekit.motion.LeadScrewThread;
import machinekit.transmission.TimingPulley;
import machinekit.transmission.TimingBeltProfile;
import pickingstation.StorageRack;
import pickingstation.PickingStationConfig;
import pickingstation.PickingStationRecipes;

class MachineAssemblyDescriptionTests {
  public static function main():Void {
    if (std.process.Environment.variable("MACHINEKIT_BELT_ONLY") == "1") {
      beltReductions();
      BeltElasticityTests.run();
      println("Belt reduction and shared-span checks passed");
      return;
    }
    run();
  }

  /** `registry` rebuilds application recipes kept out of the default registry, such as the picking station's. */
  public static function roundTrip(assembly:MachineAssembly, label:String, massAvailable:Bool = true,
      ?registry:machinekit.component.ComponentRegistry):Void {
    var rebuilt:MachineAssembly = (assembly is EndEffector) ? EndEffector.decode(assembly.encode(),
      registry) : MachineAssembly.decode(assembly.encode(),
      registry);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(rebuilt.describe())) {
      var before = assembly.encode(), after = rebuilt.encode(), offset = 0;
      while (offset < before.length && offset < after.length && before.charAt(offset) == after.charAt(offset)) offset++;
      throw '$label description changed after round trip at $offset: ' + before.substr(0,
        offset + 160) + ' versus ' + after.substr(0,
        offset + 160);
    }
    var originalBom = assembly.billOfMaterials().lines();
    var rebuiltBom = rebuilt.billOfMaterials().lines();
    originalBom.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    rebuiltBom.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    if (!Same.bom(originalBom, rebuiltBom)) throw '$label BOM changed after round trip: '
      + [for (line in originalBom) line.partNumber + "x"
      + line.quantity].join(",") + ' versus '
      + [for (line in rebuiltBom) line.partNumber + "x" + line.quantity].join(",");
    var originalFindings = assembly.check().items, rebuiltFindings = rebuilt.check().items;
    if (!Same.diagnostics(originalFindings, rebuiltFindings)) {
      var before = [for (item in originalFindings.slice(0, 3)) item.code + " " + item.subject].join("; ");
      var after = [for (item in rebuiltFindings.slice(0, 3)) item.code + " " + item.subject].join("; ");
      throw '$label diagnostics changed after round trip: ${originalFindings.length} [$before] versus ${rebuiltFindings.length} [$after]';
    }
    if (massAvailable) {
      var originalMass = assembly.massProperties(), restoredMass = rebuilt.massProperties();
      close(originalMass.mass, restoredMass.mass, '$label mass');
      close(originalMass.centreOfMass.x, restoredMass.centreOfMass.x, '$label mass centre x');
      close(originalMass.centreOfMass.y, restoredMass.centreOfMass.y, '$label mass centre y');
      close(originalMass.centreOfMass.z, restoredMass.centreOfMass.z, '$label mass centre z');
      if (!Same.strings(originalMass.unaccounted, restoredMass.unaccounted)
        || !Same.strings(originalMass.unaccountedInertia,
        restoredMass.unaccountedInertia)) throw '$label mass accounting changed after round trip';
      if ((originalMass.inertia
        == null) != (restoredMass.inertia == null)) throw '$label inertia availability changed after round trip';
      if (originalMass.inertia != null) {
        var first = requireInertia(originalMass.inertia);
        var second = requireInertia(restoredMass.inertia);
        close(first.xx, second.xx, '$label inertia xx');
        close(first.xy, second.xy, '$label inertia xy');
        close(first.xz, second.xz, '$label inertia xz');
        close(first.yy, second.yy, '$label inertia yy');
        close(first.yz, second.yz, '$label inertia yz');
        close(first.zz, second.zz, '$label inertia zz');
      }
    }
    var poses = assembly.solvedPoses(), restored = rebuilt.solvedPoses();
    for (member in assembly.components()) if (JsonWire.encode(poses.get(member.id))
      != JsonWire.encode(restored.get(member.id))) throw '$label pose changed for ${member.id}';
    if ((assembly is EndEffector)) {
      var originalPieces = cadbridge.EndEffectorCollision.pieces(assembly);
      var rebuiltPieces = cadbridge.EndEffectorCollision.pieces(cast(rebuilt, machinekit.robotics.EndEffector));
      if (!Same.strings(collisionSignature(originalPieces),
        collisionSignature(rebuiltPieces))) throw '$label collision pieces changed after round trip';
    }
  }

  static function collisionSignature(result:cadbridge.EndEffectorCollision.EndEffectorCollisionResult):Array<String> {
    var signatures:Array<String> = [];
    for (piece in result.pieces) {
      var members = piece.memberIds.copy();
      std.Comparison.sort(members);
      var vertices:Array<String> = [];
      for (index in 0...(piece.vertices.length / 3).toInt()) {
        var at = index * 3;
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

  static function close(a:Float, b:Float,
      label:String):Void if (Math.abs(a - b) > 1e-7 * Math.max(1, Math.abs(a))) throw '$label changed: $a versus $b';

  static function requireInertia(value:Null<cadkit.InertiaTensor>):cadkit.InertiaTensor {
    if (value != null) return value;
    throw "Missing inertia";
  }

  public static function run():Void {
    var assembly = new MachineAssembly();
    assembly.addComponent("first", new RobotFlange(50));
    assembly.addComponent("second", new RobotFlange(50));
    assembly.addMate("join", "fixed", "first", "face", "second", "face");
    assembly.exposeConnector("mount", "first", "face");
    assembly.addBomItem({partNumber: "EXTRA", description: "Unmodelled extra", quantity: 1, material: null});
    if (assembly.describe().mechanical.definitions.length
      != 1) throw "Identical recipe parts should share a mechanical definition";
    var detached = assembly.describe();
    var editableCopy = detached.mechanical;
    var firstOcc = editableCopy.occurrences[0];
    var fp = firstOcc.initialPose;
    editableCopy.occurrences[0] = {
      id: firstOcc.id,
      definition: firstOcc.definition,
      initialPose: new AssemblyFrame(42, fp.y, fp.z, fp.qx, fp.qy, fp.qz, fp.qw),
      assembly: firstOcc.assembly,
      grounded: firstOcc.grounded,
      includePath: firstOcc.includePath,
      visible: firstOcc.visible
    };
    if (editableCopy.occurrences[0].initialPose.x != 42
      || assembly.describe().mechanical.occurrences[0].initialPose.x
      == 42) throw "Description retained a mutable connector or pose from the builder";
    var encoded = assembly.encode();
    var rebuilt = MachineAssembly.decode(encoded);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(rebuilt.describe()))
      throw "Machine assembly description changed after wire round trip";
    if (rebuilt.components().length != 2) throw "Machine assembly lost a member";
    if (rebuilt.connectorNames()[0] != "mount"
      || rebuilt.billOfMaterials().lines().length != 2) throw "Machine assembly lost its exposure or BOM extra";
    var flangePart = new RobotFlange(50).bom.partNumber;
    var beforeEdit = rebuilt.billOfMaterials().quantity(flangePart);
    rebuilt.addComponent("third", new RobotFlange(50));
    if (rebuilt.billOfMaterials().quantity(flangePart)
      != beforeEdit + 1) throw "Editing a rebuilt assembly did not update its evaluated BOM";
    nestedRoundTrip();
    tripSwitchRoundTrip();
    includedConnectorRuntime();
    suctionInterfaceRoundTrip();
    documentRoundTrip();
    transmissionsFollowTheirParts();
    passiveRoundTrip();
    beltReductions();
    BeltElasticityTests.run();
    motorsDriveJoints();
    electricalSizing();
    nestedProcessDriveRoundTrip();
    transmissionsCarryAllowances();
    changerDocumentRoundTrip();
    fullEoatDocumentRoundTrip();
    documentEditsAndUndo();
    recipeAssemblyReconcile();
    mechanicalRecords();
    libraryRoundTrips();
    EndEffectorSetTests.run();
    ComponentContractTests.massProperties();
    ComponentContractTests.ports();
    RecipeContractTests.run();
  }

  static function tripSwitchRoundTrip():Void {
    var inner = new MachineAssembly();
    inner.addComponent("base", new RobotFlange(50));
    var slider = new RobotFlange(50);
    var collision = machinekit.component.CollisionHullFacet.fromBoxes([
      [-20, -20, 0, -10, 20, 5],
      [10, -20, 0, 20, 20, 5]
    ]);
    @:privateAccess slider.addFacet(collision);
    inner.addComponent("slider", slider);
    inner.addMateOnAxis("slide",
      "prismatic",
      "base",
      "face",
      "slider",
      "face",
      new AssemblyVector(1, 0, 0),
      0,
      {lower: 0, upper: 10, velocity: null, effort: null, overtravel: 2, rackingTolerance: 0.5});
    var state = new AssemblyState(inner.definition());
    var trigger = state.worldConnector("slider", "face");
    var axis = AssemblyFrames.transformVector(state.worldConnector("base", "face"), 1, 0, 0);
    var contact = new machinekit.motion.LimitSwitch();
    var trip = contact.connector("trip").frame;
    var basePose = AssemblyFrames.identity();
    var pose = new AssemblyFrame(trigger.x - axis.x - trip.x, trigger.y - axis.y - trip.y, trigger.z - axis.z - trip.z,
      basePose.qx, basePose.qy, basePose.qz, basePose.qw);
    inner.addComponent("switch", contact, pose);
    inner.addTripSwitch("home", "slide", "switch", {instanceId: "slider", connectorName: "face"}, -1);
    inner.addSwitch("in-window", "slide", {lower: 0, upper: 1, velocity: null, effort: null});
    var outer = new MachineAssembly();
    outer.include("axis", inner);
    var saved = outer.describe();
    if (saved.machine.switches.length != 0
      || saved.subassemblies.length != 1 || saved.subassemblies[0].machine.switches[0].joint != "slide"
      || saved.mechanical.switches != null) throw "Trip switches must be saved locally in their owning machine level";
    var restored = MachineAssembly.decode(outer.encode());
    var flat = restored.definition();
    var sliderDefinition = [for (entry in flat.definitions) if (entry.collisionHulls != null) entry][0];
    if (materia.project.CanonicalJson.write(sliderDefinition.collisionHulls)
      != materia.project.CanonicalJson.write(collision.hulls))
      throw "Authored collision pieces must survive nested assembly round trip";
    var switches = flat.switches;
    if (switches == null || switches.length != 1
      || switches[0].id != "axis/home" || switches[0].part != "axis/switch" || Math.abs(switches[0].trip + 1)
      > 1e-9) throw "Nested trip switch references and geometry must survive wire round trip";
    if (restored.describe().subassemblies[0].machine.sensors.length
      != 1) throw "Window sensors must coexist with geometry trip switches";
    var model = new AssemblyModel();
    restored.addTo(model, "machine");
    var exported = model.definition().switches;
    if (exported == null
      || exported[0].joint != "machine/axis/slide") throw "Trip switch export must map the containing model prefix";
  }

  static function electricalSizing():Void {
    var mains = new machinekit.power.AcMains(ThreePhase, new machinekit.power.AcRmsVoltage(400), 50);
    var rectifier = new machinekit.power.ThreePhaseRectifier(mains,
      new machinekit.power.DcCurrent(20),
      4,
      240,
      120,
      100,
      8000);
    var dc = rectifier.outputRating("power1");
    if (Math.abs(dc.voltage.volts() - 565.685424949238) > 1e-9
      || dc.current.amps() != 20) throw "The 400 V three-phase rectifier lost its DC bus or current rating";
    var rectifierType = rectifier.componentType();
    if (rectifierType == null) throw "The rectifier needs a saved component recipe";
    var restoredSource = rectifierType.create(rectifier.values()).electricalSource();
    if (restoredSource == null || Math.abs(restoredSource.outputRating("power4").voltage.volts() - dc.voltage.volts())
      > 1e-9) throw "Rectifier reconstruction lost the explicit AC-to-DC conversion";
    var wrongMains = false;
    try {
      new machinekit.power.ThreePhaseRectifier(new machinekit.power.AcMains(SinglePhase,
        new machinekit.power.AcRmsVoltage(230), 50),
        new machinekit.power.DcCurrent(20));
    } catch (_:Exception) {
      wrongMains = true;
    }
    if (!wrongMains) throw "A three-phase rectifier accepted single-phase mains";
    var highMotor = machinekit.motion.ServoMotor.model("GENERIC-HV-SERVO-750W");
    var highDriver = new MotorDriver("GENERIC-400V-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(20));
    var highLoad = new machinekit.motion.ServoElectricalLoad(highMotor.actuator("hv", "hv", dc.voltage.volts(), 0.5),
      highMotor.rating.electrical,
      highDriver);
    highLoad.check(highDriver, dc.voltage, "hv");
    MotorDriver.validateVoltage(highDriver.rating, dc.voltage);
    var wrongBus = false;
    try MotorDriver.validateVoltage(highDriver.rating, new machinekit.power.DcVoltage(310));
    catch (_:Exception) {
      wrongBus = true;
    }
    if (!wrongBus) throw "A 400 V class amplifier accepted a 200 V class DC bus";
    var lowVoltage = machinekit.motion.ServoMotor.model("GENERIC-LV-SERVO-200W");
    var lowDriver = new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(25));
    var lowLoad = new machinekit.motion.ServoElectricalLoad(lowVoltage.actuator("lv", "lv", 48, 0.5),
      lowVoltage.rating.electrical,
      lowDriver);
    lowLoad.check(lowDriver, new machinekit.power.DcVoltage(48), "lv");
    var lowType = lowVoltage.componentType();
    if (lowType == null) throw "The low-voltage winding needs a saved catalogue recipe";
    var restoredLow = lowType.create(lowVoltage.values()).motorDrive();
    if (restoredLow == null) throw "Rebuilding the low-voltage catalogue motor lost its drive";
    var restoredWinding:Null<machinekit.motion.ServoElectricalRating> = restoredLow.electricalRating();
    if (restoredWinding == null || restoredWinding.backEmfConstant != lowVoltage.rating.electrical.backEmfConstant)
      throw "Rebuilding the low-voltage catalogue motor changed its winding";
    var lowRejected = false;
    try {
      lowLoad.check(new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(5)),
        new machinekit.power.DcVoltage(48),
        "lv");
    } catch (_:Exception) {
      lowRejected = true;
    }
    if (!lowRejected || lowLoad.peakPower > 800 || lowLoad.regenerativePower
      > 600.000001) throw "The 48 V reference winding lost its amplifier, loss or regenerative requirements";
    function definition(assembly:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new cadkit.modeling.AssemblyModel("mm");
      assembly.addTo(model, "");
      return model.definition("electrical-bank");
    }
    function bank(current:Float, regeneration:Float):MachineAssembly {
      var assembly = new MachineAssembly();
      assembly.addComponent("base", new RobotFlange(50));
      assembly.addComponent("supply",
        new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(310),
        new machinekit.power.DcCurrent(current),
        2,
        120,
        60,
        30,
        regeneration));
      for (i in 0...2) {
        var id = 'motor$i', driver = 'driver$i';
        assembly.addComponent(id, machinekit.motion.ServoMotor.model("GENERIC-SERVO-400W"));
        assembly.addComponent(driver,
          new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(10)));
        assembly.connectPorts('power$i', "supply", 'power${i + 1}', driver, "power");
        assembly.addMateOnAxis('turn$i', "continuous", "base", "face", id, "shaftAxis", new AssemblyVector(0, 1, 0));
        assembly.addMotor(id, 'turn$i', id, driver);
      }
      return assembly;
    }
    for (bad in [{current: 6.0, regeneration: 3000.0}, {current: 12.0, regeneration: 0.0}]) {
      var rejected = false;
      try {
        definition(bank(bad.current, bad.regeneration));
      } catch (_:Exception) {
        rejected = true;
      }
      if (!rejected) throw "A shared supply accepted excessive servo power or regeneration";
    }
    var good = definition(bank(12, 3000));
    if (good.actuators == null || good.actuators.length != 2) throw "A correctly sized servo bank lost a drive";
    var motor = machinekit.motion.ServoMotor.model("GENERIC-SERVO-750W");
    var driver = new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(10));
    var load = new machinekit.motion.ServoElectricalLoad(motor.actuator("z", "z", 310, 0.5),
      motor.rating.electrical,
      driver);
    var undercurrent = false, undervoltage = false;
    try {
      load.check(driver, new machinekit.power.DcVoltage(310), "z");
    } catch (_:Exception) {
      undercurrent = true;
    }
    try {
      load.check(new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(20)),
        new machinekit.power.DcVoltage(48),
        "z");
    } catch (_:Exception) {
      undervoltage = true;
    }
    if (!undercurrent || !undervoltage) throw "Servo winding current and back-EMF constraints were not enforced";
    var noRoot = false;
    try {
      new machinekit.motion.LeadScrewThread(Ball, 16, 5);
    } catch (_:Exception) {
      noRoot = true;
    }
    if (!noRoot) throw "An unspecified ball race root was silently guessed";
    var small = new machinekit.motion.LeadScrewThread(Ball, 12, 4, 1, RightHand, 9.2);
    if (Math.abs(small.rootDiameter() - 9.2) > 1e-12) throw "Ball race ignored its stated root";
  }

  static function nestedProcessDriveRoundTrip():Void {
    var spindle = new MachineAssembly();
    spindle.addComponent("base", new RobotFlange(50));
    spindle.addComponent("servo", machinekit.motion.ServoMotor.model("GENERIC-SERVO-400W"));
    spindle.addComponent("driver", new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(10)));
    spindle.addComponent("supply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(310),
      new machinekit.power.DcCurrent(10),
      1,
      120,
      60,
      30,
      2000));
    spindle.connectPorts("servo-power", "supply", "power1", "driver", "power");
    spindle.addMateOnAxis("turn", "continuous", "base", "face", "servo", "shaftAxis", new AssemblyVector(0, 1, 0));
    spindle.addMotor("spindle",
      "turn",
      "servo",
      "driver",
      0.5,
      null,
      {speedChannel: "spindle.speed", directionChannel: "spindle.direction", radiansPerSpeedUnit: 1.0});
    var outer = new MachineAssembly();
    outer.include("mill", spindle);
    var restored = MachineAssembly.decode(outer.encode());
    var motors = restored.derived().motors;
    if (motors == null
      || motors.length != 1 || motors[0].actuator != "mill/spindle") throw "A nested rebuild dropped its spindle motor";
    var binding = motors[0].processVelocity;
    if (binding == null
      || binding.speedChannel != "mill/spindle.speed") throw "A nested rebuild dropped its spindle velocity drive";
    var two = new MachineAssembly();
    two.include("first", spindle);
    two.include("second", spindle);
    var pair = MachineAssembly.decode(two.encode()).derived().motors;
    if (pair == null || pair.length != 2) throw "Two included mills lost their motors";
    var firstDrive = pair[0].processVelocity, secondDrive = pair[1].processVelocity;
    if (firstDrive == null || secondDrive == null || firstDrive.speedChannel != "first/spindle.speed"
      || secondDrive.speedChannel != "second/spindle.speed" || firstDrive.directionChannel
      == secondDrive.directionChannel) throw "Two included mills lost their distinct process channels";
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, outer);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var fromDocument = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    var savedMotors = fromDocument.derived().motors;
    if (savedMotors == null || savedMotors.length != 1
      || savedMotors[0].processVelocity == null) throw "A saved nested assembly dropped its spindle velocity drive";
    reopened.close();
    document.close();
  }

  static function includedConnectorRuntime():Void {
    var inner = new MachineAssembly();
    inner.addComponent("part", new RobotFlange(50));
    var outer = new MachineAssembly();
    outer.addComponent("base", new RobotFlange(50));
    outer.include("unit", inner);
    outer.addMemberConnector("unit/part", "outerMount", AssemblyFrames.identity());
    outer.addMate("attach", "fixed", "base", "face", "unit/part", "outerMount");
    if (outer.solvedPoses().get("unit/part") == null) throw "Outer connector was lost during pose solve";
    if (outer.massProperties().mass <= 0) throw "Outer connector was lost during mass solve";
    var restored = MachineAssembly.decode(outer.encode());
    if (JsonWire.encode(outer.solvedPoses().get("unit/part")) != JsonWire.encode(restored.solvedPoses()
      .get("unit/part"))) throw "Outer connector was lost during nested round trip";
    if (restored.subassemblies().length != 1
      || restored.subassemblies()[0].id != "unit") throw "Included builder was not restored";
  }

  static function suctionInterfaceRoundTrip():Void {
    var assembly = new MachineAssembly();
    assembly.addComponent("cup", new SuctionCup(20, 10, null, null, PushIn(4)));
    var rebuilt = MachineAssembly.decode(assembly.encode());
    switch rebuilt.components()[0].component.port("vacuum").iface {
      case PushIn(size):
        if (size != 4) throw "Suction cup port diameter changed";
      case _:
        throw "Suction cup port interface changed";
    }
  }

  static function nestedRoundTrip():Void {
    var inner = new MachineAssembly();
    inner.addComponent("first", new RobotFlange(50));
    inner.addComponent("second", new RobotFlange(50));
    inner.addMate("join", "fixed", "first", "face", "second", "face");
    inner.addConstraint("closure", "fixed", "first", "face", "second", "face", 0.2);
    inner.exposeConnector("mount", "first", "face");
    var middle = new MachineAssembly();
    middle.include("pair", inner);
    middle.exposeConnector("mount", "pair/first", "face");
    var outer = new MachineAssembly();
    outer.addComponent("base", new RobotFlange(50));
    outer.include("unit", middle);
    outer.addMate("attach", "fixed", "base", "face", "unit/pair/first", "face");
    outer.exposeConnector("tip", "unit/pair/second", "face");
    var description = outer.describe();
    if (description.mechanical.assemblies == null || description.mechanical.assemblies.length
      != 2) throw "Included assemblies were not preserved as nested definitions";
    if (description.mechanical.occurrences.length
      != 2) throw "Included members were not grouped into an assembly occurrence";
    var flat = AssemblyDefinitionFlattener.flatten(description.mechanical);
    if (flat.occurrences.length != outer.components().length
      || flat.joints.length != 3) throw "Nested assembly did not flatten to the original members and joints";
    var expected = ["base", "unit/pair/first", "unit/pair/second"];
    for (index in 0...expected.length) if (flat.occurrences[index].id
      != expected[index]) throw 'Nested member path changed at $index';
    var jointById = new Map<String, materia.assembly.AssemblyDefinition.KinematicJoint>();
    for (joint in flat.joints) jointById.set(joint.id, joint);
    var nestedClosure = jointById.get("unit/pair/closure");
    if (!jointById.exists("unit/pair/join") || nestedClosure == null || nestedClosure.closureTolerance != 0.2
      || !jointById.exists("attach")) throw "Nested joint paths changed during flattening";
    roundTrip(outer, "nested assembly");
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, outer);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var restored = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    if (JsonWire.encode(outer.describe()) != JsonWire.encode(restored.describe()))
      throw "Nested MachineKit assembly changed after document round trip";
    var nestedInstance:Null<InstanceElement> = null;
    for (element in reopened.allElements()) if (element.kind == "instance") {
      var instance = cast(element, InstanceElement);
      if (reopened.definition(instance.definitionId).recipe == cadkit.parametric.AssemblyMemberEvaluator.NESTED_RECIPE
        && instance.name == "unit") nestedInstance = instance;
    }
    if (nestedInstance == null) throw "Nested assembly is not a document instance";
    var nestedShape = reopened.definitionOutput(nestedInstance, "body");
    if (nestedShape.volume() <= 1) throw "Nested assembly retained placeholder geometry";
    reopened.close();
    document.close();
  }

  /** A coupling's ratio comes from the parts that drive it, so editing a part changes it. */
  static function transmissionsFollowTheirParts():Void {
    for (version in 2...MachineAssembly.SCHEMA_VERSION) {
      var oldRejected = false;
      var oldVersion:machinekit.assembly.MachineAssemblyDescription.DescriptionVersion = {schemaVersion: version};
      var oldText = std.wire.JsonWire.encode(oldVersion);
      try MachineAssembly.decode(oldText) catch (error:Exception) oldRejected =
        '$error'.indexOf('expected v${MachineAssembly.SCHEMA_VERSION}') >= 0;
      if (!oldRejected) throw 'The v$version machine schema needs a clear rejection';
    }
    var sources:Array<Transmission> = [
      Transmission.LeadScrew("screw", "nut"),
      Transmission.GearMesh("driver", "driven"),
      Transmission.RackAndPinion("pinion", null),
      Transmission.TimingBelt("belt", "pulley"),
      Transmission.RollerChain(null, "sprocket")
    ];
    for (source in sources) {
      var record:machinekit.assembly.MachineAssemblyDescription.TransmissionRecord = {
        coupling: "term",
        source: source,
        sense: Opposite,
        leaderZero: 10
      };
      var saved = std.wire.JsonWire.encode(record);
      var restored:machinekit.assembly.MachineAssemblyDescription.TransmissionRecord =
        switch std.wire.JsonWire.decode<machinekit.assembly.MachineAssemblyDescription.TransmissionRecord>(saved) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
      if (JsonWire.encode(record) != JsonWire.encode(restored))
        throw "A typed transmission lost its source or sense on the wire";
      var mapped = machinekit.transmission.TransmissionResolver.mapSource(source, id -> "unit/" + id);
      if (Equality.equals(source, mapped)) throw "An included transmission lost its member prefix";
    }
    var sprocket = machinekit.transmission.Sprocket.forChain("ANSI25", 20, 5, 8);
    var chainRecord:machinekit.assembly.MachineAssemblyDescription.TransmissionRecord = {
      coupling: "chain",
      source: Transmission.RollerChain(null, "sprocket"),
      sense: Opposite,
      leaderZero: 0
    };
    var chainRelation = machinekit.transmission.TransmissionResolver.resolve(chainRecord, id -> sprocket);
    if (Math.abs(chainRelation.ratio + 2 / sprocket.pitchDiameter) > 1e-12
      || chainRelation.efficiency != 0.97) throw "Splitting chains from belts must preserve the relation in T2";

    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addComponent("screw", new LeadScrew(new LeadScrewThread(MetricTrapezoidal, 10, 2), 100));
    assembly.addComponent("nut", new LeadScrewNut(new LeadScrewThread(MetricTrapezoidal, 10, 2)));
    assembly.addComponent("pulley", new TimingPulley(TimingBeltProfile.GT2, 20, 5, 8));
    assembly.addComponent("belt-part", TimingBelt.twoPulley(GT2, 20, 20, 444, 6));
    assembly.addComponent("driver", new SpurGear(1, 20, 6));
    assembly.addComponent("driven", new SpurGear(1, 40, 6));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0), 10);
    for (turning in ["screw", "pulley", "driver", "driven"]) assembly.addMateOnAxis('$turning-turn',
      "continuous",
      "base",
      "face",
      turning,
      turning == "screw" ? "input" : "axis",
      new AssemblyVector(0, 1, 0));
    // A right-hand Tr10 x 2 screw: one turn moves its nut 2 mm back along the screw, from 10 mm.
    var lead = assembly.addTransmission("lead",
      "slide", "screw-turn", Transmission.LeadScrew("screw", "nut"), Same, 10);
    var belt = assembly.addTransmission("belt",
      "slide",
      "pulley-turn",
      Transmission.BeltIdler("belt-part", "pulley"),
      Opposite,
      10);
    var mesh = assembly.addTransmission("mesh",
      "driver-turn",
      "driven-turn",
      Transmission.GearMesh("driver", "driven"),
      Same);
    function near(actual:Float, expected:Float,
        what:String):Void if (!(Math.abs(actual - expected) < 1e-12)) throw '$what: $actual, expected $expected';
    near(lead, -Math.PI, "a 2 mm right-hand lead turns the screw -pi rad per mm");
    near(belt, -Math.PI / 20, "a 20-tooth GT2 pulley (40 mm round) turns 1 / pitch radius per mm");
    near(mesh, -0.5, "a 20-tooth gear turns a 40-tooth one back at half speed");
    function ratio(machine:MachineAssembly, id:String):{ratio:Float, offset:Float} {
      var couplings = machine.describe().mechanical.couplings;
      if (couplings == null) throw "Missing couplings";
      for (coupling in couplings) if (coupling.id == id) return {
        ratio: coupling.ratio,
        offset: coupling.offset
      };
      throw 'No coupling "$id"';
    }
    near(ratio(assembly, "lead").offset, 10 * Math.PI, "the screw is at zero where the slide is at 10 mm");
    // Saved, then rebuilt with a 4 mm pitch: the ratio follows the thread, not the saved number.
    var description = assembly.describe();
    var transmissions = description.machine.transmissions;
    if (transmissions == null || transmissions.length != 3) throw "The description lost its transmissions";
    var leadDrive = assembly.transmissionFor("lead");
    if (leadDrive == null) throw "The assembly lost its lead screw drive";
    if (!switch leadDrive.source {
      case LeadScrew(screw, nut):
        screw == "screw" && nut == "nut";
      default:
        false;
    }) throw "The lead screw drive names its screw";
    var baseEdited:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(description)).unwrap();
    var em = baseEdited.machine;
    var edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
      mechanical: baseEdited.mechanical,
      subassemblies: baseEdited.subassemblies,
      machine: {members: [for (member in em.members)(member.occurrence != "screw"
      && member.occurrence != "nut") ? member : {occurrence: member.occurrence, source: switch member.source {
        case Typed(id, values):
          Typed(id,
            [for (value in values) value.name != "pitch" ? value : {name: "pitch", value: SavedValue.Number(4)}]);
        case other:
          other;
      }
    }],
      memberConnectors: em.memberConnectors,
      connectorExposures: em.connectorExposures,
      portConnections: em.portConnections,
      portExposures: em.portExposures,
      transmissions: em.transmissions,
      beltPaths: em.beltPaths,
      motors: em.motors,
      encoders: em.encoders,
      bomExtras: em.bomExtras,
      cylinders: em.cylinders,
      sensors: em.sensors,
      switches: em.switches,
      designRequirements: em.designRequirements,
      counterbalances: em.counterbalances,
      switchSources: em.switchSources}};
    var rebuilt = MachineAssembly.fromDescription(edited);
    near(ratio(rebuilt, "lead").ratio, -Math.PI / 2, "a rebuilt drive takes its ratio from the edited screw");
    near(ratio(rebuilt, "lead").offset, 10 * Math.PI / 2, "and keeps the screw at zero at 10 mm");
    near(ratio(rebuilt, "mesh").ratio, -0.5, "an unedited drive keeps its ratio");
    // Through a CadKit document, as the editor would change it.
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var screwInstance:Null<InstanceElement> = null;
    for (element in document.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "nut")(cast element:InstanceElement).setOverride("pitch", 4);
      if (id != null && id.value == "screw") screwInstance = cast(element, cadkit.parametric.InstanceElement);
    }
    if (screwInstance == null) throw "The screw is not a document instance";
    screwInstance.setOverride("pitch", 4);
    var reopened = MachineAssemblyDocuments.rebuildAssembly(document.element(root.id));
    near(ratio(reopened, "lead").ratio, -Math.PI / 2, "a document edit to the screw's pitch changes its drive");
    document.close();
  }

  /** A drive's allowances: a screw's critical speed, its nut's backlash and drag, a belt's stiffness. */
  static function passiveRoundTrip():Void {
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new AssemblyModel();
      machine.addTo(model, "");
      return model.definition("passive");
    }
    var inner = new MachineAssembly();
    inner.addComponent("base", new RobotFlange(50));
    inner.addComponent("finger", new RobotFlange(50));
    inner.addMate("hinge", "revolute", "base", "face", "finger", "face");
    inner.setPassive("hinge");
    if (definition(inner).joints[0].passive != true) throw "Machine assembly lost passive joint ownership";

    var outer = new MachineAssembly();
    outer.include("gauge", inner);
    var rebuilt = MachineAssembly.decode(outer.encode());
    var flattened = definition(rebuilt);
    if (flattened.joints.length != 1 || flattened.joints[0].id != "gauge/hinge" || flattened.joints[0].passive
      != true) throw "Included passive joint did not survive machine assembly round trip";
    if (definition(rebuilt.subassemblies()[0].assembly).joints[0].passive
      != true) throw "Nested machine assembly lost its passive joint";
  }

  static function transmissionsCarryAllowances():Void {
    function near(actual:Null<Float>, expected:Float, what:String, tolerance:Float = 1e-9):Void {
      if (actual == null) throw '$what: missing value';
      if (!(Math.abs(actual - expected) <= tolerance * Math.max(1,
        Math.abs(expected)))) throw '$what: $actual, expected $expected';
    }
    var thread = new LeadScrewThread(MetricTrapezoidal, 10, 2);
    near(thread.rootDiameter(), 7.5, "a Tr10 x 2 thread's root is 7.5 mm");
    var rpm = 60 / (2 * Math.PI);
    var long = new LeadScrew(thread, 600);
    // Fixed at the motor, free at the far end: lambda 1.875 over 0.6 m at 80%, from d_r / 4 L^2 * sqrt(E / rho).
    near(long.criticalSpeed(Fixed, Free) * rpm, 706.1, "a 600 mm screw held at one end whips near 700 rpm", 1e-3);
    near(long.criticalSpeed(Fixed, Simple) * rpm, 3096.5, "a bearing at the far end lifts it over four times", 1e-3);
    near(long.criticalSpeed(Simple, Simple),
      long.criticalSpeed(Fixed, Free) * Math.PI * Math.PI / (1.875104069 * 1.875104069),
      "supports change lambda squared",
      1e-6);
    near(new LeadScrew(thread, 300).criticalSpeed(Fixed, Free) * rpm,
      4 * 706.1,
      "halving the length quadruples the speed",
      1e-3);
    near(long.criticalSpeed(Fixed, Free, 300) * rpm, 4 * 706.1, "as does a support halfway", 1e-3);
    var caught = false;
    try long.criticalSpeed(Free, Free) catch (_:Exception) caught = true;
    if (!caught) throw "A screw with both ends free has nothing to hold it";

    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addComponent("screw", long);
    assembly.addComponent("nut", new LeadScrewNut(thread));
    assembly.addMateOnAxis("slide",
      "prismatic",
      "base",
      "face",
      "slider",
      "face",
      new AssemblyVector(0, 1, 0),
      0,
      {lower: -1e-9, upper: 1e-9, velocity: null, effort: null});
    assembly.addMateOnAxis("turn", "continuous", "base", "face", "screw", "input", new AssemblyVector(0, 1, 0));
    assembly.addTransmission("lead", "slide", "turn", Transmission.LeadScrew("screw", "nut"), Same);
    var cap = assembly.supportScrew("lead", Fixed, Free);
    near(cap, long.criticalSpeed(Fixed, Free), "the cap is the screw's critical speed");
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new AssemblyModel("mm");
      machine.addTo(model, "");
      return model.definition("allowances");
    }
    function term(machine:MachineAssembly, id:String):materia.assembly.AssemblyDefinition.AssemblyJointCoupling {
      var couplings = definition(machine).couplings;
      if (couplings == null) throw "Missing couplings";
      for (coupling in couplings) if (coupling.id == id) return coupling;
      throw 'Missing coupling "$id"';
    }
    function turnLimit(built:materia.assembly.AssemblyDefinition):Float {
      for (joint in built.joints) if (joint.id == "turn") {
        var velocity = joint.limits.velocity;
        if (velocity == null) throw "The screw's joint has no speed limit";
        return velocity;
      }
      throw "no screw joint";
    }
    var built = definition(assembly);
    near(turnLimit(built), cap, "the screw's joint is capped at it");
    var resolved = LeadScrew.relation(long, new LeadScrewNut(thread), 1);
    near(resolved.ratio, 2 * Math.PI / thread.signedLead(), "the screw resolves its ratio and efficiency together");
    near(resolved.efficiency, thread.efficiency(), "the resolved efficiency comes from the thread");
    if (resolved.basis("ratio") != machinekit.transmission.ValueBasis.Derived
      || resolved.basis("backlash") != machinekit.transmission.ValueBasis.Assumed)
      throw "A relation distinguishes derived motion from assumed nut allowances";
    var basis = machinekit.transmission.ValueBasis.Catalog;
    var savedBasis = std.wire.JsonWire.encode(basis);
    var restoredBasis:machinekit.transmission.ValueBasis =
      switch std.wire.JsonWire.decode<machinekit.transmission.ValueBasis>(savedBasis) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    if (basis != restoredBasis) throw "The value basis lost its wire identity";

    var builtCouplings = built.couplings;
    if (builtCouplings == null) throw "Missing couplings";
    var coupling = builtCouplings[0];
    var backlash = coupling.backlash, drag = coupling.drag, stiffness = coupling.stiffness;
    near(backlash == null ? 0 : backlash,
      new LeadScrewNut(thread).backlash(),
      "a screw drive has its nut's backlash allowance");
    near(drag == null ? 0 : drag, new LeadScrewNut(thread).drag(), "and its drag");
    if (stiffness != null) throw "A screw drive is rigid until it is given a stiffness";
    // Rebuilt from the description with a different screw length, the cap follows the part.
    var description:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(assembly.describe())).unwrap();
    var again = definition(MachineAssembly.fromDescription(description));
    near(turnLimit(again), cap, "a rebuilt screw keeps its cap");
    var transmissions = description.machine.transmissions;
    if (transmissions == null || transmissions.length != 1) throw "Rebuilt screw transmission disappeared";
    var unsupported = transmissions[0];
    transmissions[0] = {
      coupling: unsupported.coupling,
      source: unsupported.source,
      sense: unsupported.sense,
      leaderZero: unsupported.leaderZero,
      stiffness: unsupported.stiffness,
      backlash: unsupported.backlash,
      drag: unsupported.drag,
      near: null,
      far: null,
      unsupported: unsupported.unsupported,
      dampingRatio: unsupported.dampingRatio,
      calibration: unsupported.calibration,
      rackReducer: unsupported.rackReducer,
      rackPreload: unsupported.rackPreload
    };
    var withoutSupport = MachineAssembly.fromDescription(description);
    var reset = definition(withoutSupport), resetLimit:Null<Float> = null;
    for (joint in reset.joints) if (joint.id == "turn") resetLimit = joint.limits.velocity;
    if (resetLimit != null) throw "Removing screw support must clear its stale critical-speed cap";
    var driveRecord = assembly.transmissionFor("lead");
    if (driveRecord == null
      || driveRecord.near != Fixed || driveRecord.far != Free) throw "The drive records how its screw is held";
    caught = false;
    try assembly.supportScrew("lead", Free, Free) catch (_:Exception) caught = true;
    if (!caught) throw "Two free ends are refused";

    // A GT2 belt's stiffness: EA from its width, over the strand and the rest of the loop.
    var belt = TimingBelt.twoPulley(GT2, 20, 20, 444, 6);
    near(belt.carriageStiffness(0),
      2500 * 6 * (1 / 444 + 1 / (belt.length - 444)),
      "a belt carriage's stiffness is EA over its two free lengths");
    near(belt.carriageStiffness(0) / TimingBelt.twoPulley(GT2, 20, 20, 444, 12).carriageStiffness(0),
      0.5,
      "a wider belt is proportionally stiffer");
    assembly.addComponent("pulley", new TimingPulley(GT2, 20, 8, 6));
    assembly.addComponent("belt-part", belt, new AssemblyFrame(0, 0, 0, 0, -Math.sqrt(0.5), 0, Math.sqrt(0.5)));
    assembly.addMateOnAxis("pulley-turn", "continuous", "base", "face", "pulley", "axis", new AssemblyVector(0, 1, 0));
    assembly.addComponent("belt-idler",
      new TimingPulley(GT2, 20, 8, 6),
      materia.assembly.AssemblyFrames.translation(0, 0, 444));
    var beltState = new cadkit.modeling.AssemblyState(assembly.definition());
    assembly.addMemberConnector("pulley",
      "beltWrap",
      materia.assembly.AssemblyFrames.inverse(beltState.worldPose("pulley")));
    assembly.addMemberConnector("slider",
      "beltClamp",
      materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(beltState.worldPose("slider")),
      materia.assembly.AssemblyFrames.translation(0, -belt.wraps()[0].radius, 222)));
    assembly.addBeltPath({
      belt: "belt-part",
      clamp: {instanceId: "slider", connectorName: "beltClamp"},
      wraps: [{instanceId: "pulley", connectorName: "beltWrap"}, {instanceId: "belt-idler", connectorName: "front"}]
    });
    assembly.addTransmission("belt", "slide", "pulley-turn", Transmission.TimingBelt("belt-part", "pulley"), Same);
    var run = belt.strands()[0];
    var delta = belt.clampDistance(0, 222, run.startY) - belt.anchorDistance(0, belt.anchorPhase(0));
    var a = delta - belt.length * Math.floor(delta / belt.length);
    var attachedStiffness = 2500 * 6 * (1 / a + 1 / (belt.length - a));
    var withBelt = definition(assembly);
    var beltCouplings = withBelt.couplings;
    if (beltCouplings == null) throw "Missing couplings";
    var beltCoupling = beltCouplings[1];
    var beltStiffness = beltCoupling.stiffness, beltDrag = beltCoupling.drag, beltBacklash = beltCoupling.backlash;
    near(beltStiffness == null ? 0 : beltStiffness, attachedStiffness, "the belt's stiffness reaches its coupling");
    near(beltDrag == null ? 0 : beltDrag, TimingBelt.DEFAULT_DRAG, "with a belt's drag");
    if (beltBacklash != null) throw "A belt has no backlash";

    function changed(memberId:String, field:String, value:SavedValue):MachineAssembly {
      var baseDescription:MachineAssemblyDescription =
        std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(assembly.describe())).unwrap();
      var dm = baseDescription.machine;
      var updatedDescription:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
        mechanical: baseDescription.mechanical,
        subassemblies: baseDescription.subassemblies,
        machine: {members: [for (member in dm.members) member.occurrence
        != memberId ? member : {occurrence: member.occurrence, source: switch member.source {
          case Typed(id, values):
            Typed(id, [for (entry in values) entry.name != field ? entry : {name: field, value: value}]);
          case other:
            other;
        }
      }],
        memberConnectors: dm.memberConnectors,
        connectorExposures: dm.connectorExposures,
        portConnections: dm.portConnections,
        portExposures: dm.portExposures,
        transmissions: dm.transmissions,
        beltPaths: dm.beltPaths,
        motors: dm.motors,
        encoders: dm.encoders,
        bomExtras: dm.bomExtras,
        cylinders: dm.cylinders,
        sensors: dm.sensors,
        switches: dm.switches,
        designRequirements: dm.designRequirements,
        counterbalances: dm.counterbalances,
        switchSources: dm.switchSources}};
      return MachineAssembly.fromDescription(updatedDescription);
    }
    var incompatible = changed("nut", "pitch", SavedValue.Number(3));
    var incompatibleErrors = [for (item in incompatible.check().items) if (item.severity == Error) item.message];
    if (incompatibleErrors.length == 0 || incompatibleErrors[0].indexOf("update the nut")
      < 0) throw "An incompatible nut rebuilds with an actionable transmission diagnostic: "
      + incompatibleErrors.join("; ");
    var unresolvedIncluded = new MachineAssembly();
    unresolvedIncluded.include("bad", incompatible);
    if (!unresolvedIncluded.check().hasErrors()) throw "Including an unresolved transmission retains its diagnostic";
    var edited = changed("belt-part", "width", SavedValue.Number(12));
    if (edited.check().warnings().length == 0 || edited.check().warnings().join(" ").indexOf("belt")
      < 0) throw "A rebuilt coupling warns about the transmission whose stored snapshot changed";
    var readOnly = false;
    try assembly.addCoupling("belt",
      "turn", "pulley-turn", 2) catch (error:Exception) readOnly = '$error'.indexOf("read-only") >= 0;
    if (!readOnly) throw "A transmission-owned coupling must reject edits by id";
    near(term(changed("belt-part", "width", SavedValue.Number(12)), "belt").stiffness,
      2 * attachedStiffness,
      "rebuilt belt stiffness follows its width");
    if (!changed("belt-part", "centreDistance",
      SavedValue.Number(888)).check().hasErrors()) throw "A belt length edit requires matching wrap attachments";
    var plain = term(changed("nut", "kind", SavedValue.Token("PlainBronze")), "lead");
    near(plain.backlash, 0.15, "a changed nut kind changes backlash");
    near(plain.drag, 0.01, "a changed nut kind changes drag");
    var ball = term(changed("nut", "kind", SavedValue.Token("BallNut")), "lead");
    near(ball.efficiency, 0.9, "a changed ball nut changes efficiency");
    near(ball.backlash, 0.01, "a changed ball nut changes backlash");
    near(turnLimit(definition(changed("screw", "length", SavedValue.Number(300)))),
      cap * 4,
      "a changed screw length recomputes its critical speed");
    var beltDocument = new Document();
    var beltRoot = MachineAssemblyDocuments.defineAssembly(beltDocument, assembly);
    for (element in beltDocument.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "belt-part")(cast element:InstanceElement).setOverride("width", 12);
    }
    near(term(MachineAssemblyDocuments.rebuildAssembly(beltDocument.element(beltRoot.id)), "belt").stiffness,
      2 * attachedStiffness,
      "a document belt edit recomputes stiffness");
    beltDocument.close();
    var nested = new MachineAssembly();
    nested.include("unit", assembly);
    near(term(nested, "unit/belt").stiffness, attachedStiffness, "an included belt keeps its stiffness");
    near(term(nested, "unit/lead").backlash, 0.05, "an included nut keeps its backlash");
    var restored = MachineAssembly.decode(nested.encode());
    near(term(restored.subassemblies()[0].assembly, "belt").stiffness,
      attachedStiffness,
      "a reconstructed included assembly resolves its belt");
    assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, State(1.0));
    near(term(MachineAssembly.decode(assembly.encode()), "lead").dampingRatio,
      1.0,
      "non-belt transmission damping survives saved assembly reconstruction");
    var invalidDamping = false;
    try assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, State(-1.0))
    catch (error:Exception) invalidDamping = '$error'.indexOf("damping ratio") >= 0;
    if (!invalidDamping) throw "Negative transmission damping was accepted";
    near(term(assembly, "lead").dampingRatio, 1.0, "a rejected damping edit leaves the drive unchanged");
    assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, Clear);
    if (term(assembly, "lead").dampingRatio != null) throw "Clearing stated screw damping restores its default";
    assembly.setTransmissionOverrides("belt", State(123), State(0.2), State(0.01));
    var measured = term(changed("belt-part", "width", SavedValue.Number(12)), "belt");
    near(measured.stiffness, 123, "a stated stiffness survives a part edit");
    near(measured.backlash, 0.2, "a stated backlash survives a part edit");
    near(measured.drag, 0.01, "a stated drag survives a part edit");
    if (measured.assumed == null || measured.assumed.indexOf("belt stiffness") >= 0
      || measured.assumed.indexOf("belt drag") >= 0 || measured.assumed.indexOf("belt efficiency")
      < 0) throw "Stated overrides remove only their own assumption labels";

    assembly.setTransmissionOverrides("belt", Clear);
    near(term(assembly, "belt").backlash, 0.2, "clearing stiffness leaves stated backlash alone");
    near(term(assembly, "belt").drag, 0.01, "clearing stiffness leaves stated drag alone");
    assembly.setTransmissionOverrides("belt", Leave, Clear, Clear);
    near(term(assembly, "belt").stiffness, attachedStiffness, "clearing an override resolves the part again");
    var beltAssumed = term(assembly, "belt").assumed;
    if (beltAssumed == null
      || beltAssumed.indexOf("belt stiffness") < 0) throw "Clearing overrides restores part provenance";
    assembly.addCoupling("plain", "turn", "pulley-turn", 2, 0, 0.8, 1000, 0.03, 0.001, ["plain compliance"]);
    assembly.addComponent("chain-sprocket", machinekit.transmission.Sprocket.forChain("ANSI40", 20, 6, 5));
    var chainDescription = assembly.describe();
    for (i in 0...chainDescription.machine.transmissions.length) {
      var record = chainDescription.machine.transmissions[i];
      if (record.coupling == "belt") {
        chainDescription.machine.transmissions[i] = {
          coupling: record.coupling,
          source: Transmission.RollerChain("nut", "chain-sprocket"),
          sense: record.sense,
          leaderZero: record.leaderZero,
          stiffness: record.stiffness,
          backlash: record.backlash,
          drag: record.drag,
          near: record.near,
          far: record.far,
          unsupported: record.unsupported,
          dampingRatio: record.dampingRatio,
          calibration: record.calibration,
          rackReducer: record.rackReducer,
          rackPreload: record.rackPreload
        };
      }
    }
    var badChain = MachineAssembly.fromDescription(chainDescription);
    var chainErrors = [for (item in badChain.check().items) if (item.code == "transmission.parts") item.message];
    if (chainErrors.length != 1 || chainErrors[0].indexOf("not a roller chain")
      < 0) throw "A non-chain member rebuilds with a named chain repair diagnostic";
    var plainSaved = term(MachineAssembly.decode(assembly.encode()), "plain");
    near(plainSaved.efficiency, 0.8, "a plain coupling keeps its efficiency through the frozen schema");
    near(plainSaved.stiffness, 1000, "a plain coupling keeps its stiffness through the frozen schema");
    if (plainSaved.assumed == null || plainSaved.assumed.indexOf("plain compliance")
      < 0) throw "The frozen schema retains a plain coupling's assumptions";


    var gearA = new SpurGear(1, 20, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0.1);
    var gearB = new SpurGear(1, 40, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0.2);
    near(machinekit.transmission.GearPair.relation(gearA, gearB, 1).backlash,
      0.03,
      "gear tangential backlash becomes driver radians");
    var rack = new machinekit.transmission.Rack(1, 20, 6, SpurGear.STANDARD_PRESSURE_ANGLE, null, 0.05);
    near(machinekit.transmission.Rack.relation(gearA, rack, 1).backlash,
      0.15,
      "rack and pinion clearances add in millimetres");
    near(machinekit.transmission.Rack.relation(gearA, null, 1).backlash,
      0.1,
      "an unmodelled rack still carries the pinion allowance");

  }

  /** A stepper's actuator comes from its ratings and supply, and follows the motor part. */
  static function motorsDriveJoints():Void {
    function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-12):Void if (!(Math.abs(actual
      - expected) < tolerance)) throw '$what: $actual, expected $expected';
    var genericServo = machinekit.motion.ServoMotor.model("GENERIC-SERVO-50W");
    var genericActuator = genericServo.actuator("generic", "joint", 24, 0.5);
    if (genericActuator.assumed == null
      || genericActuator.assumed.indexOf("servo ratings") < 0) throw "Generic servo ratings must say they are assumed";
    var statedServo = new machinekit.motion.ServoMotor(genericServo.rating);
    if (statedServo.actuator("stated",
      "joint", 24, 0.5).assumed != null) throw "Explicit servo ratings must retain their stated basis";
    var motor = NemaStepper.frame(23);
    // 1.26 N m holding; on 24 V its 2.5 mH winding passes rated 2.8 A up to 24 / (50 x 2.5 mH x 2.8 A).
    var corner = 24 / (50 * 2.5e-3 * 2.8);
    near(motor.pullOutTorque(corner / 2, 24), 1.26, "below the corner speed a stepper pulls its holding torque");
    near(motor.pullOutTorque(2 * corner, 24), 0.63, "above it, its torque falls as 1 / speed");
    near(motor.usableTorque(), 0.63, "half the holding torque is the usable torque");
    near(motor.usableSpeed(24), 2 * corner, "and it holds that up to twice the corner speed");
    near(motor.usableSpeed(48), 4 * corner, "a higher supply keeps the torque to a higher speed");
    if (NemaStepper.frame(23, 70).rating() != null) throw "A generic-length motor has no rating";
    // A Tr10 x 2 thread with a 0.1 friction nut passes about 40% of the motor's work to the nut.
    var thread = new LeadScrewThread(MetricTrapezoidal, 10, 2);
    near(thread.efficiency(), 0.403, "a Tr10 x 2 screw is about 40% efficient", 0.002);
    near(thread.efficiency(0), 1, "a frictionless screw is lossless", 1e-12);
    if (!(new LeadScrewThread(MetricTrapezoidal,
      10, 2, 4).efficiency() > thread.efficiency())) throw "A steeper lead is more efficient";

    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addComponent("motor", motor);
    assembly.addComponent("screw", new LeadScrew(thread, 100));
    assembly.addComponent("nut", new LeadScrewNut(thread));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    assembly.addMateOnAxis("turn", "continuous", "base", "face", "screw", "input", new AssemblyVector(0, 1, 0));
    assembly.addTransmission("lead", "slide", "turn", Transmission.LeadScrew("screw", "nut"), Same);
    assembly.addComponent("driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24)));
    assembly.addMotor("drive", "turn", "motor", "driver");
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new AssemblyModel("mm");
      machine.addTo(model, "");
      return model.definition("motorised");
    }
    function actuatorsOf(targetDef:materia.assembly
      .AssemblyDefinition):Array<materia.assembly.AssemblyDefinition.AssemblyActuator> {
      var actuators = targetDef.actuators;
      if (actuators == null) throw "The assembly has no actuators";
      return actuators;
    }
    function efficiencyOf(targetDef:materia.assembly.AssemblyDefinition):Float {
      var couplings = targetDef.couplings;
      if (couplings == null || couplings.length != 1) throw "The assembly has no coupling";
      var efficiency = couplings[0].efficiency;
      if (efficiency == null) throw "The coupling has no efficiency";
      return efficiency;
    }
    var built = definition(assembly);
    var actuators = actuatorsOf(built);
    if (actuators.length != 1 || actuators[0].joint != "turn") throw "The motor drives its joint";
    var rotor = actuators[0].rotorInertia;
    near(actuators[0].maxEffort, 0.63, "the actuator gets the usable torque");
    near(actuators[0].maxRate, 2 * corner, "and the usable speed");
    near(rotor == null ? 0 : rotor, 3.0e-5, "and the rotor's inertia");
    var steps = actuators[0].fullStepsPerRevolution;
    near(steps == null ? 0 : steps, 200, "and 200 full steps a turn from its 1.8 degree step");
    if (actuators[0].microsteps != 16
      || actuators[0].maxStepRate != 200000) throw "The actuator must carry its driver setting and step-input ceiling";
    function driverChanged(current:Float, voltage:Float, microsteps:Int):MachineAssembly {
      var baseDescription:MachineAssemblyDescription =
        std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(assembly.describe())).unwrap();
      var dm = baseDescription.machine;
      var updatedDescription:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
        mechanical: baseDescription.mechanical,
        subassemblies: baseDescription.subassemblies,
        machine: {members: [for (member in dm.members) member.occurrence
        != "driver" ? member : {occurrence: member.occurrence, source: switch member.source {
          case Typed(id, values):
            Typed(id, [for (entry in values) {name: entry.name, value: switch entry.name {
              case "current":
                SavedValue.Number(current);
              case "voltage":
                SavedValue.Number(voltage);
              case "microsteps":
                SavedValue.Integer(microsteps);
              default:
                entry.value;
            }
            }]);
          case other:
            other;
        }
      }],
        memberConnectors: dm.memberConnectors,
        connectorExposures: dm.connectorExposures,
        portConnections: dm.portConnections,
        portExposures: dm.portExposures,
        transmissions: dm.transmissions,
        beltPaths: dm.beltPaths,
        motors: dm.motors,
        encoders: dm.encoders,
        bomExtras: dm.bomExtras,
        cylinders: dm.cylinders,
        sensors: dm.sensors,
        switches: dm.switches,
        designRequirements: dm.designRequirements,
        counterbalances: dm.counterbalances,
        switchSources: dm.switchSources}};
      return MachineAssembly.fromDescription(updatedDescription);
    }
    var derated = actuatorsOf(definition(driverChanged(1.4, 24, 32)))[0];
    near(derated.maxEffort, 0.315, "half driver current halves usable holding torque");
    near(derated.maxRate, 4 * corner, "half driver current raises the reactance corner");
    if (derated.microsteps != 32
      || derated.maxStepRate != 200000) throw "Editing a driver must rebuild its actuator settings";
    var higherVoltage = actuatorsOf(definition(driverChanged(2.8, 48, 16)))[0];
    near(higherVoltage.maxRate, 4 * corner, "driver voltage rebuilds the torque-speed curve");
    near(higherVoltage.maxEffort, 0.63, "voltage does not change holding torque");
    var deratedTorqueSpeed = derated.torqueSpeed;
    if (deratedTorqueSpeed == null) throw "Missing torque-speed curve";
    var changedCurve = robotkit.model.TorqueSpeedCurve.unflatten(deratedTorqueSpeed);
    near(changedCurve.torqueAt(0), 0.63, "the derated curve scales its holding torque");
    near(changedCurve.torqueAt(4 * corner), 0.315, "the curve and planning limits agree after derating");
    var prefixed = new MachineAssembly();
    prefixed.include("unit", driverChanged(1.4, 24, 32));
    var prefixedMotor = actuatorsOf(definition(prefixed))[0];
    if (prefixedMotor.id != "unit/drive"
      || prefixedMotor.microsteps != 32) throw "Included motor and driver references must retain their prefix";
    near(prefixedMotor.maxEffort, derated.maxEffort, "inclusion resolves the same current-limited torque");
    var rejectedDriver = false;
    try assembly.addMotor("bad-driver", "turn", "motor", "base") catch (_:Exception) rejectedDriver = true;
    if (!rejectedDriver) throw "A non-driver member cannot supply an actuator";
    assembly.addComponent("wrong-family",
      new MotorDriver("GENERIC-SERVO-AMP",
      new machinekit.power.PhaseRmsCurrent(1),
      1,
      new machinekit.power.DcVoltage(24)));
    rejectedDriver = false;
    try assembly.addMotor("bad-family", "turn", "motor",
      "wrong-family") catch (error:Exception) rejectedDriver = '$error'.indexOf("different drive families") >= 0;
    if (!rejectedDriver) throw "Motor and driver families must match";
    rejectedDriver = false;
    try driverChanged(3, 24, 16) catch (_:Exception) rejectedDriver = true;
    if (!rejectedDriver) throw "Driver current above the motor's rating must be rejected";
    if (actuatorsOf(definition(assembly)).length
      != 1) throw "Rejected bindings must leave the original actuator intact";
    near(efficiencyOf(built), thread.efficiency(), "the lead screw's coupling carries its efficiency");
    var stepper = actuators[0];
    if (stepper.drive != "stepper") throw "A NEMA motor's actuator is a stepper drive";
    var holding = stepper.holdingTorque, curve = stepper.torqueSpeed;
    if (holding == null || curve == null) throw "A stepper's actuator has no pull-out curve";
    near(holding, 1.26, "a stepper records its holding torque");
    var pullOut = robotkit.model.TorqueSpeedCurve.unflatten(curve);
    near(pullOut.torqueAt(corner / 2), 1.26, "its curve holds the holding torque below the corner speed");
    near(pullOut.torqueAt(2 * corner), 0.63, "and the usable torque at the usable speed");
    near(pullOut.torqueAt(4 * corner), 0.315, "and falls as 1 / speed beyond");
    near(pullOut.torqueAt(1.8 * corner),
      motor.pullOutTorque(1.8 * corner, 24),
      "within 1% of the motor's pull-out torque between points",
      0.01 * 1.26);
    near(pullOut.torqueAt(7 * corner), motor.pullOutTorque(7 * corner, 24), "including the tail", 0.01 * 1.26);
    // A servo part drives a joint the same way, through the MotorDrive hook: its peak torque and maximum speed
    // are what a planner relies on, and its rated torque bounds the average.
    var servoMachine = new MachineAssembly();
    servoMachine.addComponent("base", new RobotFlange(50));
    servoMachine.addComponent("servo", new TestServo());
    servoMachine.addMateOnAxis("turn", "continuous", "base", "face", "servo", "shaft", new AssemblyVector(0, 1, 0));
    servoMachine.addComponent("driver",
      new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(40)));
    servoMachine.addComponent("supply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(48),
      new machinekit.power.DcCurrent(40),
      1,
      120,
      60,
      30,
      1000));
    servoMachine.connectPorts("servo-power", "supply", "power1", "driver", "power");
    servoMachine.addMotor("servo-drive", "turn", "servo", "driver");
    var servoActuator = actuatorsOf(definition(servoMachine))[0];
    if (servoActuator.drive != "servo") throw "A servo part's actuator is a servo drive";
    near(servoActuator.maxEffort, 1.9, "a servo's usable effort is its peak torque");
    near(servoActuator.maxRate, 500, "and its usable rate its maximum speed");
    var ratedTorque = servoActuator.ratedTorque,
      encoder = servoActuator.encoderCounts,
      servoSteps = servoActuator.fullStepsPerRevolution;
    near(ratedTorque == null ? 0 : ratedTorque, 0.64, "its rated torque is kept");
    if (encoder != null
      || servoActuator.encoder != "servo-drive.encoder") throw "A servo's intrinsic encoder must be an actual sensor";
    var intrinsic = definition(servoMachine).encoders;
    if (intrinsic == null || intrinsic.length != 1
      || intrinsic[0].counts != 4096) throw "A servo's intrinsic sensor must retain its encoder counts";
    if (servoSteps != null) throw "A servo has no full steps";
    // A shaft encoder on the servo's back shaft is its feedback: the actuator points at it and holds no count of its own,
    // and a linear scale on a rail's carriage joint is a separate, load-side encoder. Both come back from a saved description.
    servoMachine.addComponent("encoder", new machinekit.motion.ShaftEncoder(4096));
    servoMachine.addMate("encoder-mount", "fixed", "servo", "shaft", "encoder", "mount");
    servoMachine.addEncoder("servo-drive.encoder", "turn", "encoder", "servo-drive");
    var feedback = definition(servoMachine);
    var encoders = feedback.encoders;
    if (encoders == null || encoders.length != 1) throw "The assembly records its encoder";
    if (encoders[0].joint != "turn" || encoders[0].kind != "incremental" || encoders[0].counts != 4096
      || encoders[0].index != true) throw "A shaft encoder records its kind, counts and index on its joint";
    var feedbackActuator = actuatorsOf(feedback)[0];
    if (feedbackActuator.encoder != "servo-drive.encoder" || feedbackActuator.encoderCounts
      != null) throw "The motor it reads points at the encoder and holds no count of its own";
    // A wired encoder can use the intrinsic sensor's conventional id. Later feedback keeps it as a sensor.
    servoMachine.addComponent("second-encoder", new machinekit.motion.ShaftEncoder(8192));
    servoMachine.addMate("second-encoder-mount", "fixed", "servo", "shaft", "second-encoder", "mount");
    servoMachine.addEncoder("alternate-feedback", "turn", "second-encoder", "servo-drive");
    var rewired = definition(servoMachine);
    if (rewired.encoders == null || rewired.encoders.length != 2 || actuatorsOf(rewired)[0].encoder
      != "alternate-feedback")
      throw "Rewiring must retain the previous explicitly wired sensor, even with the intrinsic id";
    // A closed-loop stepper: the same encoder on a NEMA motor's joint, which comes back from a saved description.
    var closed = new MachineAssembly();
    closed.addComponent("base", new RobotFlange(50));
    closed.addComponent("motor", motor);
    closed.addComponent("encoder", new machinekit.motion.ShaftEncoder(1024, false, false));
    closed.addMateOnAxis("turn", "continuous", "base", "face", "motor", "shaftAxis", new AssemblyVector(0, 1, 0));
    closed.addMate("encoder-mount", "fixed", "motor", "mountFace", "encoder", "mount");
    closed.addComponent("driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24)));
    closed.addMotor("closed-drive", "turn", "motor", "driver");
    closed.addEncoder("closed-encoder", "turn", "encoder", "closed-drive");
    roundTrip(closed, "closed-loop stepper", false);
    var closedDefinition = definition(closed);
    var closedEncoders = closedDefinition.encoders;
    if (closedEncoders == null || closedEncoders[0].counts != 1024
      || closedEncoders[0].index == true) throw "A shaft encoder without an index records none";
    if (actuatorsOf(closedDefinition)[0].encoder
      != "closed-encoder") throw "A stepper's encoder is recorded on its actuator";
    var bindingDocument = new Document();
    var bindingRoot = MachineAssemblyDocuments.defineAssembly(bindingDocument, closed);
    var bindingReopened = DocumentCodec.decode(DocumentCodec.encode(bindingDocument), false, false);
    var restoredBinding = MachineAssemblyDocuments.rebuildAssembly(bindingReopened.element(bindingRoot.id));
    var restoredDefinition = definition(restoredBinding);
    if (JsonWire.encode(restoredDefinition.actuators) != JsonWire.encode(closedDefinition.actuators)
      || JsonWire.encode(restoredDefinition.encoders) != JsonWire.encode(closedDefinition.encoders))
      throw "Document load must recompile the motor and retain its wired encoder binding";
    bindingReopened.close();
    bindingDocument.close();
    var railed = new MachineAssembly();
    railed.addComponent("base", new RobotFlange(50));
    railed.addComponent("slider", new RobotFlange(50));
    railed.addComponent("scale", new machinekit.motion.LinearScale(300, 200, true, false));
    railed.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    railed.addMate("scale-mount", "fixed", "base", "face", "scale", "mount");
    railed.addEncoder("scale-encoder", "slide", "scale");
    var scaleEncoders = definition(railed).encoders;
    if (scaleEncoders == null
      || scaleEncoders.length != 1 || scaleEncoders[0].kind != "absolute" || scaleEncoders[0].counts != 200
      || scaleEncoders[0].index == true) throw "A linear scale records absolute counts per millimetre and no index";
    roundTrip(railed, "rail with a linear scale", false);
    // A nested assembly's encoders keep their prefix and their motor's.
    var host = new MachineAssembly();
    host.addComponent("floor", new RobotFlange(50));
    host.include("cell", closed);
    var hosted = definition(host).encoders;
    if (hosted == null || hosted.length != 1 || hosted[0].id != "cell/closed-encoder"
      || hosted[0].joint != "cell/turn" || actuatorsOf(definition(host))[0].encoder
      != "cell/closed-encoder") throw "An included assembly's encoder is prefixed with it";
    var rejected = false;
    try railed.addEncoder("bad", "slide", "base") catch (_:Exception) rejected = true;
    if (!rejected) throw "A part that is not an encoder cannot read a joint";
    // Rebuilt with the NEMA 17 in the motor's place, the actuator follows the motor.
    var baseDescription:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(assembly.describe())).unwrap();
    var dm = baseDescription.machine;
    var description:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
      mechanical: baseDescription.mechanical,
      subassemblies: baseDescription.subassemblies,
      machine: {members: [for (member in dm.members) switch member.occurrence {
        case "motor":
          {occurrence: member.occurrence, source: switch member.source {
            case Typed(id, values):
              Typed(id,
                [for (value in values) value.name != "model" ? value : {
                  name: "model",
                  value: SavedValue.Token("17HS19-1684S1")
                }]);
            case other:
              other;
          }
          };
        case "driver":
          {occurrence: member.occurrence, source: switch member.source {
            case Typed(id, values):
              Typed(id,
                [for (entry in values) entry.name != "current" ? entry : {
                  name: "current",
                  value: SavedValue.Number(1.68)
                }]);
            case other:
              other;
          }
          };
        case _:
          member;
      }],
        memberConnectors: dm.memberConnectors,
        connectorExposures: dm.connectorExposures,
        portConnections: dm.portConnections,
        portExposures: dm.portExposures,
        transmissions: dm.transmissions,
        beltPaths: dm.beltPaths,
        motors: dm.motors,
        encoders: dm.encoders,
        bomExtras: dm.bomExtras,
        cylinders: dm.cylinders,
        sensors: dm.sensors,
        switches: dm.switches,
        designRequirements: dm.designRequirements,
        counterbalances: dm.counterbalances,
        switchSources: dm.switchSources}};
    var rebuilt = definition(MachineAssembly.fromDescription(description));
    var rebuiltSteps = actuatorsOf(rebuilt)[0].fullStepsPerRevolution;
    near(rebuiltSteps == null ? 0 : rebuiltSteps, 200, "a rebuilt motor keeps its steps");
    near(actuatorsOf(rebuilt)[0].maxEffort, 0.225, "a rebuilt motor's actuator follows the motor part");
    near(efficiencyOf(rebuilt), thread.efficiency(), "and the screw keeps its efficiency");
  }

  static function documentRoundTrip():Void {
    var assembly = new MachineAssembly();
    assembly.addComponent("manifold", new FluidManifold(Pneumatic, 2));
    assembly.addComponent("generator", new VacuumGenerator());
    assembly.connectPorts("air", "manifold", "out1", "generator", "air");
    assembly.exposePort("supply", "manifold", "input");
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var loaded = reopened.element(root.id);
    var restored = MachineAssemblyDocuments.rebuildAssembly(loaded);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(restored.describe()))
      throw "MachineKit document changed the assembly description";
    if (restored.upstreamChain("generator",
      "air")[1] != "manifold/out1") throw "MachineKit document changed the service source";
    var count = 0;
    for (relationship in reopened.allRelationships()) if (relationship.typeName
      == MachineAssemblyDocuments.PORT_CONNECTION) {
      count++;
      relationship.setProperty(TypedProperty.text("machinekit.assembly.fromPort", "out2"));
    }
    if (count != 1) throw "Port connection was not saved as a document relationship";
    var edited = MachineAssemblyDocuments.rebuildAssembly(loaded);
    if (edited.describe().machine.portConnections[0].fromPort != "out2" || edited.upstreamChain("generator",
      "air")[1] != "manifold/out2") throw "Editing a document port connection did not change the rebuilt assembly";
    reopened.close();
    document.close();
  }

  static function documentEditsAndUndo():Void {
    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    var document = new Document();
    MachineAssemblyDocuments.defineAssembly(document, assembly);
    var root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var roots = 0;
    for (element in document.allElements()) {
      var kind = element.property("cadkit.assembly.kind");
      if (kind != null && kind.value == "root") roots++;
    }
    if (roots != 1) throw "Saving twice created duplicate assembly roots";
    if (!document.undo()) throw "Saving did not create an undo step";
    if (!document.redo()) throw "Saving did not create a redo step";
    var edited = false;
    for (relationship in document.allRelationships()) if (relationship.typeName == "cadkit.joint") {
      relationship.setProperty(TypedProperty.quantity("cadkit.assembly.limitUpper",
        cadkit.parametric.QuantityKind.Scalar,
        12,
        "1"));
      edited = true;
    }
    if (!edited) throw "Joint was not saved as a relationship";
    var description = MachineAssemblyDocuments.describeAssembly(document.element(root.id));
    var upper = description.assembly.mechanical.joints[0].limits.upper;
    if (upper == null || upper != 12.0) throw "Typed joint limit edit was lost";
    var victim:Null<InstanceElement> = null;
    for (element in document.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "slider") victim = cast(element, cadkit.parametric.InstanceElement);
    }
    if (victim == null) throw "Assembly member is not an instance";
    var missing = false;
    try document.removeElement(victim.id) catch (error:Exception) missing =
      '$error'.indexOf("target of relationship") >= 0;
    if (!missing) throw "Deleting a joint endpoint silently discarded a relationship";
    document.close();
    var free = new MachineAssembly();
    free.addComponent("part", new RobotFlange(50));
    var movedDocument = new Document();
    var movedRoot = MachineAssemblyDocuments.defineAssembly(movedDocument, free);
    for (element in movedDocument.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null
        && id.value == "part") element.setPlacement(new cadkit.parametric
        .Placement(new cadkit.modeling.Plane(new cadkit.modeling.Vector(25, 0, 0),
        cadkit.modeling.Vector.X(),
        cadkit.modeling.Vector.Z())));
    }
    var movedPose = MachineAssemblyDocuments.rebuildAssembly(movedRoot).solvedPoses().get("part");
    if (movedPose == null || movedPose.x != 25) throw "Moving a document instance did not move the rebuilt assembly";
    movedDocument.close();
  }

  static function recipeAssemblyReconcile():Void {
    var oldAssembly = new MachineAssembly();
    oldAssembly.addComponent("manifold", new FluidManifold(Pneumatic, 2));
    var saved = new Document();
    MachineAssemblyDocuments.defineAssembly(saved, oldAssembly);
    var savedText = DocumentCodec.encode(saved);
    var freshAssembly = new MachineAssembly();
    freshAssembly.addComponent("manifold", new FluidManifold(Pneumatic, 3));
    var fresh = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(fresh, freshAssembly);
    var diagnostics:Array<String> = [];
    machinekit.document.MachineKitRecipes.reconcileDocument(fresh, savedText, diagnostics);
    var rebuilt = MachineAssemblyDocuments.rebuildAssembly(root);
    if (rebuilt.components()[0].component.ports().length
      != 4) throw "Reconciled assembly did not use current recipe inputs";
    fresh.close();
    saved.close();
  }

  static function changerDocumentRoundTrip():Void {
    var set = new EndEffectorSet();
    set.addComponent("master", new BayonetChangerMaster("10.07.13.00013"));
    set.mount("master", "robot");
    set.exposePort("robotAir", "master", "airIn1");
    set.exposePort("coupledAir", "master", "airOut1");
    set.changer("bayonet", "master", "tool", [{robot: "coupledAir", tool: "air"}]);
    var tool = new EndEffector();
    tool.addComponent("half", new BayonetChangerTool("10.07.13.00018"));
    tool.addComponent("generator", new VacuumGenerator(null, Thread("G1/8-M")));
    tool.addMate("generator-mount", "fixed", "half", "payload", "generator", "mount");
    tool.connectPorts("tool-air", "half", "airOut1", "generator", "air");
    tool.mount("half", "master");
    tool.exposePort("air", "half", "airIn1");
    set.addTool("manual", tool);
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, set);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var toolConnections = 0;
    for (relationship in reopened.allRelationships()) if (relationship.typeName
      == MachineAssemblyDocuments.PORT_CONNECTION
      && relationship.property("machinekit.assembly.tool") != null) toolConnections++;
    if (toolConnections != 1) throw "Tool port connection was not saved as a scoped relationship";
    var restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(set.describeSet()) != JsonWire.encode(restored.describeSet())) {
      var before = set.encode(), after = restored.encode(), offset = 0;
      while (offset < before.length && offset < after.length && before.charAt(offset) == after.charAt(offset)) offset++;
      throw "EOAT set changed after document round trip at " + offset + ": " + before.substr(offset,
        150) + " versus " + after.substr(offset,
        150);
    }
    var originalLines = set.configuration("manual").billOfMaterials().lines();
    var restoredLines = restored.configuration("manual").billOfMaterials().lines();
    originalLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    restoredLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    if (!Same.bom(originalLines, restoredLines)) throw "EOAT BOM changed after document round trip";
    if (restored.configuration("manual").upstream("tool/half",
      "airOut1").port.instanceId != "robot/master") throw "EOAT service path changed after document round trip";
    reopened.close();
    document.close();
  }

  static function fullEoatDocumentRoundTrip():Void {
    var original = eoat.EndEffectorExample.build();
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, original);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(original.describe()) != JsonWire.encode(restored.describe()))
      throw "EOAT document changed the frozen description";
    for (name in ["short", "long"]) {
      var before = original.configuration(name), after = restored.configuration(name);
      var massBefore = before.massPropertiesAtMount(), massAfter = after.massPropertiesAtMount();
      close(massBefore.mass, massAfter.mass, 'EOAT $name document mass');
      if (!Same.frame(before.mountTFrame("contact").raw(),
        after.mountTFrame("contact").raw())) throw 'EOAT $name document TCP changed';
      var upBefore = before.upstream("tool/cup", "vacuum"), upAfter = after.upstream("tool/cup", "vacuum");
      if (upBefore.external != upAfter.external || upBefore.port.instanceId != upAfter.port.instanceId
        || upBefore.port.portName != upAfter.port.portName) throw 'EOAT $name document upstream path changed';
      if (!Same.strings(collisionSignature(cadbridge.EndEffectorCollision.pieces(before)),
        collisionSignature(cadbridge.EndEffectorCollision.pieces(after))))
        throw 'EOAT $name document collision pieces changed';
    }
    reopened.close();
    document.close();
  }

  static function mechanicalRecords():Void {
    var assembly = new MachineAssembly();
    for (id in ["a", "b", "c"]) assembly.addComponent(id, new RobotFlange(50));
    assembly.addMateOnAxis("second", "prismatic", "b", "face", "c", "face", new AssemblyVector(0, 1, 0));
    assembly.addMateOnAxis("first", "prismatic", "a", "face", "b", "face", new AssemblyVector(0, 1, 0));
    assembly.addCoupling("linked", "first", "second", 2);
    var definition = assembly.describe().mechanical;
    var defCouplings = definition.couplings;
    if (defCouplings == null || definition.joints.length != 2 || definition.joints[0].id != "first"
      || definition.joints[1].id != "second"
      || defCouplings[0].id != "linked") throw "Builder did not retain authored mechanical records";
    var model = new AssemblyModel();
    assembly.addTo(model, "");
    var modelState = model.initialState(), savedState = new AssemblyState(definition);
    modelState.setJoint("first", 5);
    savedState.setJoint("first", 5);
    for (id in ["a", "b", "c"]) if (JsonWire.encode(modelState.worldPose(id))
      != JsonWire.encode(savedState.worldPose(id))) throw 'Saved definition changed the pose of "$id"';
    assembly.addMate("extra", "fixed", "a", "face", "c", "face");
    var found = false;
    for (item in assembly.check().items) if (item.code == "assembly.multiple-parents"
      && item.subject == "c") found = true;
    if (!found) throw "Direct mechanical records lost the multiple-parent diagnostic";
    var closure = new MachineAssembly();
    closure.addComponent("root", new RobotFlange(50));
    closure.addComponent("offset", new RobotFlange(50), materia.assembly.AssemblyFrames.translation(10, 0, 0));
    closure.addConstraint("check", "fixed", "root", "face", "offset", "face", 0.1);
    if (!rejectsClosure(closure) || closure.describe().mechanical.joints[0].closureTolerance != 0.1
      || !rejectsClosure(MachineAssembly.decode(closure.encode()))) throw "Saved definition lost closure tolerance";
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, closure);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var restored = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    if (restored.describe().mechanical.joints[0].closureTolerance != 0.1
      || !rejectsClosure(restored)) throw "Document lost closure tolerance";
    reopened.close();
    document.close();
    var defaultClosure = new MachineAssembly();
    defaultClosure.addComponent("a", new RobotFlange(50));
    defaultClosure.addComponent("b", new RobotFlange(50), AssemblyFrames.translation(0.002, 0, 0));
    defaultClosure.addConstraint("default", "fixed", "a", "face", "b", "face");
    if (defaultClosure.describe().mechanical.joints[0].closureTolerance != null
      || !rejectsClosure(defaultClosure)) throw "Default closure tolerance was stored or not checked";
    var metreModel = new AssemblyModel("m");
    metreModel.add("a");
    metreModel.add("b", AssemblyFrames.translation(0.000002, 0, 0));
    metreModel.connector("a", "point", AssemblyFrames.identity());
    metreModel.connector("b", "point", AssemblyFrames.identity());
    metreModel.constrain("default", "fixed", "a", "point", "b", "point");
    if (metreModel.definition().joints[0].closureTolerance
      != null) throw "AssemblyModel stored its default closure tolerance";
    var metreRejected = false;
    try metreModel.solve() catch (error:Exception) metreRejected = error.message.indexOf("separated connectors") >= 0;
    if (!metreRejected) throw "Metre closure did not use the length-unit default";
  }

  static function rejectsClosure(assembly:MachineAssembly):Bool {
    try assembly.solvedPoses() catch (error:Exception) return error.message.indexOf("separated connectors") >= 0;
    return false;
  }

  static function libraryRoundTrips():Void {
    roundTrip(GearPair.mesh(new SpurGear(2, 18, 12), new SpurGear(2, 20, 12)), "gear pair");
    roundTrip(new FlangeBearingAssembly(DeepGrooveBearing.metric("6204")), "flange bearing");
    roundTrip(new LinearAxis(), "linear axis");
    if (new LinearAxis().massProperties().unaccounted.length != 0) throw "Linear axis has unaccounted rail mass";
    roundTrip(new StorageRack(PickingStationConfig.defaults()), "storage rack",
      registry: PickingStationRecipes.registry());
    roundTrip(eoat.SchmalzEndEffectorExample.build(), "Schmalz end effector");
    var eoatSet = eoat.EndEffectorExample.build();
    roundTrip(eoatSet.configuration("short"), "EOAT short configuration");
    roundTrip(eoatSet.configuration("long"), "EOAT long configuration");
  }
  static function beltReductions():Void {
    function close(actual:Float, expected:Float, label:String):Void {
      if (Math.abs(actual - expected) > 1e-8) throw '$label: $actual versus $expected';
    }
    var belt = TimingBelt.twoPulley(GT2, 20, 40, 120, 6);
    var run = belt.strands()[0];
    var middleX = (run.startX + run.endX) / 2, middleY = (run.startY + run.endY) / 2;
    close(belt.clampDistanceAt(middleX, middleY),
      belt.clampDistance(0, middleX, middleY),
      "clamp span follows the physical connector");
    var wrapRejected = false;
    try belt.clampDistanceAt(run.startX, run.startY) catch (_:Exception) wrapRejected = true;
    if (!wrapRejected) throw "A clamp on a pulley wrap must be rejected";
    var missingRejected = false;
    try belt.clampDistanceAt(middleX, middleY + 3) catch (_:Exception) missingRejected = true;
    if (!missingRejected) throw "A clamp outside straight spans must be rejected";
    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addMemberConnector("base", "driver", AssemblyFrames.axial(0, 0, 0));
    assembly.addMemberConnector("base", "driven", AssemblyFrames.axial(120, 0, 0));
    assembly.addComponent("driver", new TimingPulley(GT2, 20, 8, 6));
    assembly.addComponent("driven", new TimingPulley(GT2, 40, 8, 6), AssemblyFrames.translation(120, 0, 0));
    assembly.addComponent("belt", belt);
    // Axial connectors carry the part's axis as their +Y (`AssemblyFrames.axial`): the pulleys spin about it.
    assembly.addMateOnAxis("input", "continuous", "base", "driver", "driver", "front", new AssemblyVector(0, 1, 0));
    assembly.addMateOnAxis("output", "continuous", "base", "driven", "driven", "front", new AssemblyVector(0, 1, 0));
    assembly.addBeltPath({
      belt: "belt",
      wraps: [{instanceId: "driver", connectorName: "front"}, {instanceId: "driven", connectorName: "front"}]
    });
    close(assembly.addTransmission("reduction",
      "input",
      "output",
      Transmission.BeltReduction("belt", "driver", "driven"),
      Same),
      0.5,
      "belt reduction keeps direction and derives tooth ratio");
    var wrongSense = false;
    try machinekit.transmission.BeltStretch.reduction(belt,
      {
        belt: "belt",
        wraps: [{instanceId: "driver", connectorName: "front"}, {instanceId: "driven", connectorName: "front"}]
      },
      "input",
      "output",
      "driver",
      "driven",
      assembly.definition(),
      TimingBelt.reduction(belt, new TimingPulley(GT2, 20, 8, 6), new TimingPulley(GT2, 40, 8, 6), -1))
    catch (_:machinekit.transmission.TransmissionDesignError) wrongSense = true;
    if (!wrongSense) throw "Opposite Sense on a plain loop must be rejected";
    var serpentine = new TimingBelt(GT2,
      6,
      [new BeltWrap(0, 0, 10, 1), new BeltWrap(100, 0, 10, -1), new BeltWrap(50, 60, 10, 1)]);
    if (machinekit.transmission.BeltStretch.contactDirection(serpentine,
      0, 1) != -1) throw "Back-side serpentine contact must reverse pulley direction";
    var definition = assembly.definition();
    var defCouplings = definition.couplings;
    if (defCouplings == null) throw "Missing couplings";
    var relation = defCouplings[0], spring = relation.stiffness;
    if (definition.elasticNetworks == null
      || definition.elasticNetworks.length != 1 || definition.elasticNetworks[0].couplings.length != 1
      || definition.elasticNetworks[0].spans.length != 2) throw "A shaft belt must compile to one two-span network";
    var contacts:Array<materia.assembly.AssemblyDefinition.AssemblyElasticClearance> =
      definition.elasticNetworks[0].clearances ?? throw new Exception("Missing clearances");
    if (contacts.length != 2) throw "Both leader and follower belt contacts need tooth clearance";
    assembly.addComponent("motor", NemaStepper.frame(23));
    var driver = new machinekit.motion.MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24));
    var undriven = assembly.encode();
    assembly.addComponent("amplifier", driver);
    assembly.addMotor("motor-drive", "input", "motor", "amplifier");
    if (assembly.check().hasErrors()) throw "Normal NEMA 23 usable torque must fit a 20-tooth GT2-6 belt";
    var overvoltage = MachineAssembly.decode(assembly.encode());
    overvoltage.replaceComponent("amplifier", new machinekit.motion.MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16));
    overvoltage.addComponent("overSupply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(60), new machinekit.power.DcCurrent(10)));
    overvoltage.connectPorts("overPower", "overSupply", "power1", "amplifier", "power");
    var faults = overvoltage.check();
    if (!faults.hasErrors()) throw "An overvoltage belt motor must report a design error";
    overvoltage.describe();
    if (assembly.check().hasErrors()) throw "A repaired belt motor must clear its design error";
    // Wired, its voltage is known only once a supply is connected, so the mismatch shows in the finished assembly.
    var servoAmplifier = new machinekit.motion.MotorDriver("GENERIC-SERVO-AMP",
      new machinekit.power.PhaseRmsCurrent(2.8));
    // A bus amplifier has no step input, so it cannot stand in for the fitted stepper driver.
    var swapRefused = false;
    try MachineAssembly.decode(assembly.encode()).replaceComponent("amplifier", servoAmplifier)
    catch (error:Exception) swapRefused = '$error'.indexOf("/step-dir") >= 0;
    if (!swapRefused) throw "A replacement without the fitted driver's step input must be refused";
    var mismatched = MachineAssembly.decode(undriven);
    mismatched.addComponent("amplifier", servoAmplifier);
    mismatched.addMotor("motor-drive", "input", "motor", "amplifier");
    mismatched.addComponent("servoSupply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(24), new machinekit.power.DcCurrent(10)));
    mismatched.connectPorts("servoPower", "servoSupply", "power1", "amplifier", "power");
    if (!mismatched.check().hasErrors()) throw "A mismatched belt motor and driver must report a design error";
    mismatched.describe();
    assembly.addComponent("unrelatedMotor", NemaStepper.frame(17));
    var unrelated = new machinekit.motion.MotorDriver("GENERIC-TMC2209",
      new machinekit.power.PhaseRmsCurrent(1.0),
      16,
      new machinekit.power.DcVoltage(24));
    assembly.addComponent("unrelatedDriver", unrelated);
    // An electrical fault outside this belt must not invalidate its elastic network.
    assembly.addMemberConnector("base", "other", AssemblyFrames.translation(0, 100, 0));
    assembly.addMateOnAxis("unrelated-turn",
      "continuous",
      "base",
      "other",
      "unrelatedMotor",
      "shaftAxis",
      new AssemblyVector(0, 0, 1));
    assembly.addMotor("unrelated-drive", "unrelated-turn", "unrelatedMotor", "unrelatedDriver");
    var faultyUnrelated = MachineAssembly.decode(assembly.encode());
    faultyUnrelated.replaceComponent("unrelatedDriver", new machinekit.motion.MotorDriver("GENERIC-TMC2209",
      new machinekit.power.PhaseRmsCurrent(1.0),
      16));
    faultyUnrelated.addComponent("unrelatedOverSupply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(60), new machinekit.power.DcCurrent(10)));
    faultyUnrelated.connectPorts("unrelatedOverPower", "unrelatedOverSupply", "power1", "unrelatedDriver", "power");
    faultyUnrelated.check();
    var unrelatedNetworks = faultyUnrelated.definition().elasticNetworks;
    if (unrelatedNetworks == null
      || unrelatedNetworks.length != 1) throw "An unrelated faulty motor must leave the belt network available";

    var paths = belt.freePaths(0, 1), radius = belt.wraps()[0].radius;
    if (spring == null) throw "Belt reduction did not resolve its spring";
    close(spring,
      15000 * (1 / paths[0] + 1 / paths[1]) * radius * radius / 1000,
      "two-pulley stiffness excludes engaged arcs and converts N mm to N m");
    if (relation.backlash == null || relation.backlash <= 0) throw "Belt reduction needs an assumed tooth clearance";
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(MachineAssembly.decode(assembly.encode()).describe()))
      throw "Belt reduction lost its source or attachments in a round trip";
    var included = new MachineAssembly();
    included.include("stage", assembly);
    if (included.check().hasErrors()) throw "Included belt reduction did not prefix its pulley attachments";
    var prefixed = included.definition().elasticNetworks;
    if (prefixed == null || prefixed.length != 1 || prefixed[0].id != "stage/belt"
      || prefixed[0].couplings[0] != "stage/reduction" || prefixed[0].spans[0].terms[0].joint
      != "stage/input") throw "Included belt network did not namespace every physical and joint reference";
    assembly.setTransmissionOverrides("reduction", State(12), State(0.002), State(0.003));
    var statedCouplings = assembly.definition().couplings;
    if (statedCouplings == null) throw "Missing couplings";
    var stated = statedCouplings[0];
    var statedSpring = stated.stiffness;
    if (statedSpring == null) throw "Stated reduction spring disappeared";
    close(statedSpring, 12, "reduction honors stated stiffness");
    var wrong = false;
    try TimingBelt.reduction(belt,
      new TimingPulley(HTD5M, 20, 8, 6), new TimingPulley(GT2, 40, 8, 6), 1) catch (_:Exception) wrong = true;
    if (!wrong) throw "Belt reduction accepted different tooth profiles";
    assembly.addComponent("disconnected-terminal", new TestPowerPass());
    assembly.connectPorts("disconnected-feed", "disconnected-terminal", "output", "amplifier", "power");
    var missingSupply = [for (item in assembly.check().items) if (item.code == "transmission.parts"
      && item.message.indexOf("not supplied") >= 0) item];
    if (missingSupply.length != 1) throw "A disconnected belt supply must be a transmission design diagnostic";
    assembly.describe();
  }

}

/** A servo motor with no geometry, to drive a joint through the MotorDrive hook. */
private class TestServo extends machinekit.component.MachineComponent implements machinekit.motion.MotorDrive {
  public function new() {
    super("TEST-SERVO", "test servo motor", null, true);
    addConnector("shaft", machinekit.component.ConnectorRole.Axis, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function motorDrive():Null<machinekit.motion.MotorDrive> return this;
  public function electricalRating():Null<machinekit.motion.ServoElectricalRating> return machinekit.motion.ServoMotor
    .lowVoltageWinding(0.64,
    314,
    500);
  public function actuator(id:String, joint:String,
      volts:Float, margin:Float, ?current:Float):materia.assembly.AssemblyDefinition.AssemblyActuator return {
        id: id,
        joint: joint,
        maxEffort: 1.9,
        maxRate: 500,
        rotorInertia: 2e-5,
        drive: "servo",
        ratedTorque: 0.64,
        peakTorque: 1.9,
        ratedSpeed: 314,
        maxSpeed: 500,
        encoderCounts: 4096,
        torqueSpeed: [0, 1.9, 314, 1.9, 500, 0.64]
      };

}

/** A disconnected feed-through models an electrical edit without inventing a supply voltage. */
private class TestPowerPass extends machinekit.component.MachineComponent {
  public function new() {
    super("TEST-POWER-PASS", "electrical feed-through");
    addPort({
      name: "input",
      kind: machinekit.component.PortKind.ElectricalPower,
      role: machinekit.component.PortRole.Consumer,
      iface: Unspecified,
      required: true
    });
    addPort({
      name: "output",
      kind: machinekit.component.PortKind.ElectricalPower,
      role: machinekit.component.PortRole.Supply,
      iface: Unspecified,
      required: false
    });
    addBridge("input", "output");
  }
}
