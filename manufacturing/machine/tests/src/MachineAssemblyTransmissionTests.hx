import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.parametric.InstanceElement;
import materia.machine.assembly.GearPair;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.machine.assembly.MachineAssemblyDescription.SavedValue;
import materia.machine.assembly.Sense;
import materia.machine.assembly.Transmission;
import materia.machine.component.Same;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.robotics.RobotFlange;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.motion.transmission.TimingPulley;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.Equality;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Couplings that follow their parts, their allowances, and belt reductions. */
class MachineAssemblyTransmissionTests {
  /** A coupling's ratio comes from the parts that drive it, so editing a part changes it. */
  public static function transmissionsFollowTheirParts():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    for (version in 2...MachineAssembly.SCHEMA_VERSION) {
      var oldRejected = false;
      final oldVersion:materia.machine.assembly.MachineAssemblyDescription.DescriptionVersion =
        {schemaVersion: version};
      final oldText = JsonWire.encode(oldVersion);
      try MachineAssembly.decode(oldText) catch (error:Exception) oldRejected =
        '$error'.contains('expected v${MachineAssembly.SCHEMA_VERSION}');
      if (!oldRejected) throw 'The v$version machine schema needs a clear rejection';
    }
    final sources:Array<Transmission> = [
      Transmission.LeadScrew("screw", "nut"),
      Transmission.GearMesh("driver", "driven"),
      Transmission.RackAndPinion("pinion", null),
      Transmission.TimingBelt("belt", "pulley"),
      Transmission.RollerChain(null, "sprocket")
    ];
    for (source in sources) {
      final record:materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord = {
        coupling: "term",
        source: source,
        sense: Opposite,
        leaderZero: 10
      };
      final saved = JsonWire.encode(record);
      final restored:materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord =
        switch JsonWire.decode<materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord>(saved) {
          case Ok(value): value;
          case Err(error): throw WireFailure(error);
        };
      if (JsonWire.encode(record) != JsonWire.encode(restored))
        throw "A typed transmission lost its source or sense on the wire";
      final mapped = materia.machine.assembly.TransmissionResolver.mapSource(source, id -> "unit/" + id);
      if (Equality.equals(source, mapped)) throw "An included transmission lost its member prefix";
    }
    final sprocket = materia.machine.motion.transmission.Sprocket.forChain("ANSI25", 20, 5, 8);
    final chainRecord:materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord = {
      coupling: "chain",
      source: Transmission.RollerChain(null, "sprocket"),
      sense: Opposite,
      leaderZero: 0
    };
    final chainRelation = materia.machine.assembly.TransmissionResolver.resolve(chainRecord, id -> sprocket);
    if (Math.abs(chainRelation.ratio + 2 / sprocket.pitchDiameter) > 1e-12
      || chainRelation.efficiency != 0.97) {
      throw "Splitting chains from belts must preserve the relation in T2";
    }

    final assembly = MachineAssembly();
    assembly.addComponent("base", RobotFlange(50));
    assembly.addComponent("slider", RobotFlange(50));
    assembly.addComponent("screw", LeadScrew(LeadScrewThread(MetricTrapezoidal, 10, 2), 100));
    assembly.addComponent("nut", LeadScrewNut(LeadScrewThread(MetricTrapezoidal, 10, 2)));
    assembly.addComponent("pulley", TimingPulley(TimingBeltProfile.GT2, 20, 5, 8));
    assembly.addComponent("belt-part", TimingBelt.twoPulley(GT2, 20, 20, 444, 6));
    assembly.addComponent("driver", SpurGear(1, 20, 6));
    assembly.addComponent("driven", SpurGear(1, 40, 6));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face",
      {axis: AssemblyVector(0, 1, 0), value: 10});
    for (turning in ["screw", "pulley", "driver", "driven"]) {
      assembly.addMateOnAxis('$turning-turn',
        "continuous",
        "base",
        "face",
        turning,
        turning == "screw" ? "input" : "axis",
        {axis: AssemblyVector(0, 1, 0)});
    }
    // A right-hand Tr10 x 2 screw: one turn moves its nut 2 mm back along the screw, from 10 mm.
    final lead = assembly.addTransmission("lead",
      "slide", "screw-turn", Transmission.LeadScrew("screw", "nut"), Same, 10);
    final belt = assembly.addTransmission("belt",
      "slide",
      "pulley-turn",
      Transmission.BeltIdler("belt-part", "pulley"),
      Opposite,
      10);
    final mesh = assembly.addTransmission("mesh",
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
      final couplings = machine.describe().mechanical.couplings;
      if (couplings == null) throw "Missing couplings";
      for (coupling in couplings) {
        if (coupling.id == id) {
          return {
            ratio: coupling.ratio,
            offset: coupling.offset
          };
        }
      }
      throw 'No coupling "$id"';
    }
    near(ratio(assembly, "lead").offset, 10 * Math.PI, "the screw is at zero where the slide is at 10 mm");
    // Saved, then rebuilt with a 4 mm pitch: the ratio follows the thread, not the saved number.
    final description = assembly.describe();
    final transmissions = description.machine.transmissions;
    if (transmissions == null || transmissions.length != 3) throw "The description lost its transmissions";
    final leadDrive = assembly.transmissionFor("lead");
    if (leadDrive == null) throw "The assembly lost its lead screw drive";
    if (!switch leadDrive.source {
      case LeadScrew(screw, nut):
        screw == "screw" && nut == "nut";
      default:
        false;
    }) {
      throw "The lead screw drive names its screw";
    }
    final baseEdited:MachineAssemblyDescription =
      JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(description)).unwrap();
    final em = baseEdited.machine;
    final edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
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
    final rebuilt = MachineAssembly.fromDescription(edited);
    near(ratio(rebuilt, "lead").ratio, -Math.PI / 2, "a rebuilt drive takes its ratio from the edited screw");
    near(ratio(rebuilt, "lead").offset, 10 * Math.PI / 2, "and keeps the screw at zero at 10 mm");
    near(ratio(rebuilt, "mesh").ratio, -0.5, "an unedited drive keeps its ratio");
    // Through a CadKit document, as the editor would change it.
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var screwInstance:Null<InstanceElement> = null;
    for (element in document.allElements()) {
      final id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "nut")
        (element as? InstanceElement ?? throw "The nut is not a document instance").setOverride("pitch", 4);
      if (id != null && id.value == "screw") screwInstance = cast(element, InstanceElement);
    }
    if (screwInstance == null) throw "The screw is not a document instance";
    screwInstance.setOverride("pitch", 4);
    final reopened = MachineAssemblyDocuments.rebuildAssembly(document.element(root.id));
    near(ratio(reopened, "lead").ratio, -Math.PI / 2, "a document edit to the screw's pitch changes its drive");
    document.close();
  }

  public static function beltReductions():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    function close(actual:Float, expected:Float, label:String):Void {
      if (Math.abs(actual - expected) > 1e-8) throw '$label: $actual versus $expected';
    }
    final belt = TimingBelt.twoPulley(GT2, 20, 40, 120, 6);
    final run = belt.strands()[0];
    final middleX = (run.startX + run.endX) / 2;
    final middleY = (run.startY + run.endY) / 2;
    close(belt.clampDistanceAt(middleX, middleY),
      belt.clampDistance(0, middleX, middleY),
      "clamp span follows the physical connector");
    var wrapRejected = false;
    try belt.clampDistanceAt(run.startX, run.startY) catch (_:Exception) wrapRejected = true;
    if (!wrapRejected) throw "A clamp on a pulley wrap must be rejected";
    var missingRejected = false;
    try belt.clampDistanceAt(middleX, middleY + 3) catch (_:Exception) missingRejected = true;
    if (!missingRejected) throw "A clamp outside straight spans must be rejected";
    final assembly = MachineAssembly();
    assembly.addComponent("base", RobotFlange(50));
    assembly.addMemberConnector("base", "driver", AssemblyFrames.axial(0, 0, 0));
    assembly.addMemberConnector("base", "driven", AssemblyFrames.axial(120, 0, 0));
    assembly.addComponent("driver", TimingPulley(GT2, 20, 8, 6));
    assembly.addComponent("driven", TimingPulley(GT2, 40, 8, 6), AssemblyFrames.translation(120, 0, 0));
    assembly.addComponent("belt", belt);
    // Axial connectors carry the part's axis as their +Y (`AssemblyFrames.axial`): the pulleys spin about it.
    assembly.addMateOnAxis("input", "continuous", "base", "driver", "driver", "front", {axis: AssemblyVector(0, 1, 0)});
    assembly.addMateOnAxis("output", "continuous", "base", "driven", "driven", "front",
      {axis: AssemblyVector(0, 1, 0)});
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
    try materia.machine.motion.transmission.BeltStretch.reduction(belt,
      {
        belt: "belt",
        wraps: [{instanceId: "driver", connectorName: "front"}, {instanceId: "driven", connectorName: "front"}]
      },
      {leader: "input", follower: "output", driver: "driver", driven: "driven"},
      assembly.definition(),
      TimingBelt.reduction(belt, TimingPulley(GT2, 20, 8, 6), TimingPulley(GT2, 40, 8, 6), -1))
    catch (_:materia.machine.motion.transmission.TransmissionDesignError) wrongSense = true;
    if (!wrongSense) throw "Opposite Sense on a plain loop must be rejected";
    final serpentine = TimingBelt(GT2,
      6,
      [BeltWrap(0, 0, 10, 1), BeltWrap(100, 0, 10, -1), BeltWrap(50, 60, 10, 1)]);
    if (materia.machine.motion.transmission.BeltStretch.contactDirection(serpentine,
      0, 1) != -1) {
      throw "Back-side serpentine contact must reverse pulley direction";
    }
    final definition = assembly.definition();
    final defCouplings = definition.couplings;
    if (defCouplings == null) throw "Missing couplings";
    final relation = defCouplings[0];
    final spring = relation.stiffness;
    if (definition.elasticNetworks == null
      || definition.elasticNetworks.length != 1 || definition.elasticNetworks[0].couplings.length != 1
      || definition.elasticNetworks[0].spans.length != 2) {
      throw "A shaft belt must compile to one two-span network";
    }
    final contacts:Array<materia.assembly.AssemblyDefinition.AssemblyElasticClearance> =
      definition.elasticNetworks[0].clearances ?? throw Exception("Missing clearances");
    if (contacts.length != 2) throw "Both leader and follower belt contacts need tooth clearance";
    assembly.addComponent("motor", NemaStepper.frame(23));
    final driver = MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(2.8),
      16,
      materia.machine.control.power.DcVoltage(24));
    final undriven = assembly.encode();
    assembly.addComponent("amplifier", driver);
    assembly.addMotor("motor-drive", "input", "motor", "amplifier");
    if (assembly.check().hasErrors()) throw "Normal NEMA 23 usable torque must fit a 20-tooth GT2-6 belt";
    final overvoltage = MachineAssembly.decode(assembly.encode());
    overvoltage.replaceComponent("amplifier", MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(2.8),
      16));
    overvoltage.addComponent("overSupply",
      materia.machine.motion.PowerSupply(materia.machine.control.power.DcVoltage(60),
      materia.machine.control.power.DcCurrent(10)));
    overvoltage.connectPorts("overPower", "overSupply", "power1", "amplifier", "power");
    final faults = overvoltage.check();
    if (!faults.hasErrors()) throw "An overvoltage belt motor must report a design error";
    overvoltage.describe();
    if (assembly.check().hasErrors()) throw "A repaired belt motor must clear its design error";
    // Wired, its voltage is known only once a supply is connected, so the mismatch shows in the finished assembly.
    final servoAmplifier = MotorDriver("GENERIC-SERVO-AMP",
      materia.machine.control.power.PhaseRmsCurrent(2.8));
    // A bus amplifier has no step input, so it cannot stand in for the fitted stepper driver.
    var swapRefused = false;
    try MachineAssembly.decode(assembly.encode()).replaceComponent("amplifier", servoAmplifier)
    catch (error:Exception) swapRefused = '$error'.contains("/step-dir");
    if (!swapRefused) throw "A replacement without the fitted driver's step input must be refused";
    final mismatched = MachineAssembly.decode(undriven);
    mismatched.addComponent("amplifier", servoAmplifier);
    mismatched.addMotor("motor-drive", "input", "motor", "amplifier");
    mismatched.addComponent("servoSupply",
      materia.machine.motion.PowerSupply(materia.machine.control.power.DcVoltage(24),
      materia.machine.control.power.DcCurrent(10)));
    mismatched.connectPorts("servoPower", "servoSupply", "power1", "amplifier", "power");
    if (!mismatched.check().hasErrors()) throw "A mismatched belt motor and driver must report a design error";
    mismatched.describe();
    assembly.addComponent("unrelatedMotor", NemaStepper.frame(17));
    final unrelated = MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1.0),
      16,
      materia.machine.control.power.DcVoltage(24));
    assembly.addComponent("unrelatedDriver", unrelated);
    // An electrical fault outside this belt must not invalidate its elastic network.
    assembly.addMemberConnector("base", "other", AssemblyFrames.translation(0, 100, 0));
    assembly.addMateOnAxis("unrelated-turn",
      "continuous",
      "base",
      "other",
      "unrelatedMotor",
      "shaftAxis",
      {axis: AssemblyVector(0, 0, 1)});
    assembly.addMotor("unrelated-drive", "unrelated-turn", "unrelatedMotor", "unrelatedDriver");
    final faultyUnrelated = MachineAssembly.decode(assembly.encode());
    faultyUnrelated.replaceComponent("unrelatedDriver", MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1.0),
      16));
    faultyUnrelated.addComponent("unrelatedOverSupply",
      materia.machine.motion.PowerSupply(materia.machine.control.power.DcVoltage(60),
      materia.machine.control.power.DcCurrent(10)));
    faultyUnrelated.connectPorts("unrelatedOverPower", "unrelatedOverSupply", "power1", "unrelatedDriver", "power");
    faultyUnrelated.check();
    final unrelatedNetworks = faultyUnrelated.definition().elasticNetworks;
    if (unrelatedNetworks == null
      || unrelatedNetworks.length != 1) {
      throw "An unrelated faulty motor must leave the belt network available";
    }

    final paths = belt.freePaths(0, 1);
    final radius = belt.wraps()[0].radius;
    if (spring == null) throw "Belt reduction did not resolve its spring";
    close(spring,
      15000 * (1 / paths[0] + 1 / paths[1]) * radius * radius / 1000,
      "two-pulley stiffness excludes engaged arcs and converts N mm to N m");
    if (relation.backlash == null || relation.backlash <= 0) throw "Belt reduction needs an assumed tooth clearance";
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(MachineAssembly.decode(assembly.encode()).describe()))
      throw "Belt reduction lost its source or attachments in a round trip";
    final included = MachineAssembly();
    included.include("stage", assembly);
    if (included.check().hasErrors()) throw "Included belt reduction did not prefix its pulley attachments";
    final prefixed = included.definition().elasticNetworks;
    if (prefixed == null || prefixed.length != 1 || prefixed[0].id != "stage/belt"
      || prefixed[0].couplings[0] != "stage/reduction" || prefixed[0].spans[0].terms[0].joint
      != "stage/input") {
      throw "Included belt network did not namespace every physical and joint reference";
    }
    assembly.setTransmissionOverrides("reduction", State(12), State(0.002), State(0.003));
    final statedCouplings = assembly.definition().couplings;
    if (statedCouplings == null) throw "Missing couplings";
    final stated = statedCouplings[0];
    final statedSpring = stated.stiffness;
    if (statedSpring == null) throw "Stated reduction spring disappeared";
    close(statedSpring, 12, "reduction honors stated stiffness");
    var wrong = false;
    try TimingBelt.reduction(belt,
      TimingPulley(HTD5M, 20, 8, 6), TimingPulley(GT2, 40, 8, 6), 1) catch (_:Exception) wrong = true;
    if (!wrong) throw "Belt reduction accepted different tooth profiles";
    assembly.addComponent("disconnected-terminal", TestPowerPass());
    assembly.connectPorts("disconnected-feed", "disconnected-terminal", "output", "amplifier", "power");
    final missingSupply = [for (item in assembly.check().items) if (item.code == "transmission.parts"
      && item.message.contains("not supplied")) item];
    if (missingSupply.length != 1) throw "A disconnected belt supply must be a transmission design diagnostic";
    assembly.describe();
  }

  public static function transmissionsCarryAllowances():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    function near(actual:Null<Float>, expected:Float, what:String, tolerance:Float = 1e-9):Void {
      if (actual == null) throw '$what: missing value';
      if (!(Math.abs(actual - expected) <= tolerance * Math.max(1,
        Math.abs(expected)))) {
        throw '$what: $actual, expected $expected';
      }
    }
    final thread = LeadScrewThread(MetricTrapezoidal, 10, 2);
    near(thread.rootDiameter(), 7.5, "a Tr10 x 2 thread's root is 7.5 mm");
    final rpm = 60 / (2 * Math.PI);
    final long = LeadScrew(thread, 600);
    // Fixed at the motor, free at the far end: lambda 1.875 over 0.6 m at 80%, from d_r / 4 L^2 * sqrt(E / rho).
    near(long.criticalSpeed(Fixed, Free) * rpm, 706.1, "a 600 mm screw held at one end whips near 700 rpm", 1e-3);
    near(long.criticalSpeed(Fixed, Simple) * rpm, 3096.5, "a bearing at the far end lifts it over four times", 1e-3);
    near(long.criticalSpeed(Simple, Simple),
      long.criticalSpeed(Fixed, Free) * Math.PI * Math.PI / (1.875104069 * 1.875104069),
      "supports change lambda squared",
      1e-6);
    near(LeadScrew(thread, 300).criticalSpeed(Fixed, Free) * rpm,
      4 * 706.1,
      "halving the length quadruples the speed",
      1e-3);
    near(long.criticalSpeed(Fixed, Free, 300) * rpm, 4 * 706.1, "as does a support halfway", 1e-3);
    var caught = false;
    try long.criticalSpeed(Free, Free) catch (_:Exception) caught = true;
    if (!caught) throw "A screw with both ends free has nothing to hold it";

    final assembly = MachineAssembly();
    assembly.addComponent("base", RobotFlange(50));
    assembly.addComponent("slider", RobotFlange(50));
    assembly.addComponent("screw", long);
    assembly.addComponent("nut", LeadScrewNut(thread));
    assembly.addMateOnAxis("slide",
      "prismatic",
      "base",
      "face",
      "slider",
      "face",
      {axis: AssemblyVector(0, 1, 0), value: 0, limits: {lower: -1e-9, upper: 1e-9, velocity: null, effort: null}});
    assembly.addMateOnAxis("turn", "continuous", "base", "face", "screw", "input", {axis: AssemblyVector(0, 1, 0)});
    assembly.addTransmission("lead", "slide", "turn", Transmission.LeadScrew("screw", "nut"), Same);
    final cap = assembly.supportScrew("lead", Fixed, Free);
    near(cap, long.criticalSpeed(Fixed, Free), "the cap is the screw's critical speed");
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      final model = AssemblyModel("mm");
      machine.addTo(model, "");
      return model.definition("allowances");
    }
    function term(machine:MachineAssembly, id:String):materia.assembly.AssemblyDefinition.AssemblyJointCoupling {
      final couplings = definition(machine).couplings;
      if (couplings == null) throw "Missing couplings";
      for (coupling in couplings) {
        if (coupling.id == id) return coupling;
      }
      throw 'Missing coupling "$id"';
    }
    function turnLimit(built:materia.assembly.AssemblyDefinition):Float {
      for (joint in built.joints) {
        if (joint.id == "turn") {
          final velocity = joint.limits.velocity;
          if (velocity == null) throw "The screw's joint has no speed limit";
          return velocity;
        }
      }
      throw "no screw joint";
    }
    final built = definition(assembly);
    near(turnLimit(built), cap, "the screw's joint is capped at it");
    final resolved = LeadScrew.relation(long, LeadScrewNut(thread), 1);
    near(resolved.ratio, 2 * Math.PI / thread.signedLead(), "the screw resolves its ratio and efficiency together");
    near(resolved.efficiency, thread.efficiency(), "the resolved efficiency comes from the thread");
    if (resolved.basis("ratio") != materia.material.ValueBasis.Derived
      || resolved.basis("backlash") != materia.material.ValueBasis.Assumed) {
      throw "A relation distinguishes derived motion from assumed nut allowances";
    }
    final basis = materia.material.ValueBasis.Catalog;
    final savedBasis = JsonWire.encode(basis);
    final restoredBasis:materia.material.ValueBasis =
      switch JsonWire.decode<materia.material.ValueBasis>(savedBasis) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    if (basis != restoredBasis) throw "The value basis lost its wire identity";

    final builtCouplings = built.couplings;
    if (builtCouplings == null) throw "Missing couplings";
    final coupling = builtCouplings[0];
    final backlash = coupling.backlash;
    final drag = coupling.drag;
    final stiffness = coupling.stiffness;
    near(backlash ?? 0,
      LeadScrewNut(thread).backlash(),
      "a screw drive has its nut's backlash allowance");
    near(drag ?? 0, LeadScrewNut(thread).drag(), "and its drag");
    if (stiffness != null) throw "A screw drive is rigid until it is given a stiffness";
    // Rebuilt from the description with a different screw length, the cap follows the part.
    final description:MachineAssemblyDescription =
      JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(assembly.describe())).unwrap();
    final again = definition(MachineAssembly.fromDescription(description));
    near(turnLimit(again), cap, "a rebuilt screw keeps its cap");
    final transmissions = description.machine.transmissions;
    if (transmissions == null || transmissions.length != 1) throw "Rebuilt screw transmission disappeared";
    final unsupported = transmissions[0];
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
    final withoutSupport = MachineAssembly.fromDescription(description);
    final reset = definition(withoutSupport);
    var resetLimit:Null<Float> = null;
    for (joint in reset.joints) {
      if (joint.id == "turn") resetLimit = joint.limits.velocity;
    }
    if (resetLimit != null) throw "Removing screw support must clear its stale critical-speed cap";
    final driveRecord = assembly.transmissionFor("lead");
    if (driveRecord == null
      || driveRecord.near != Fixed || driveRecord.far != Free) {
      throw "The drive records how its screw is held";
    }
    caught = false;
    try assembly.supportScrew("lead", Free, Free) catch (_:Exception) caught = true;
    if (!caught) throw "Two free ends are refused";

    // A GT2 belt's stiffness: EA from its width, over the strand and the rest of the loop.
    final belt = TimingBelt.twoPulley(GT2, 20, 20, 444, 6);
    near(belt.carriageStiffness(0),
      2500 * 6 * (1 / 444 + 1 / (belt.length - 444)),
      "a belt carriage's stiffness is EA over its two free lengths");
    near(belt.carriageStiffness(0) / TimingBelt.twoPulley(GT2, 20, 20, 444, 12).carriageStiffness(0),
      0.5,
      "a wider belt is proportionally stiffer");
    assembly.addComponent("pulley", TimingPulley(GT2, 20, 8, 6));
    assembly.addComponent("belt-part", belt, AssemblyFrame(0, 0, 0, 0, -Math.sqrt(0.5), 0, Math.sqrt(0.5)));
    assembly.addMateOnAxis("pulley-turn", "continuous", "base", "face", "pulley", "axis",
      {axis: AssemblyVector(0, 1, 0)});
    assembly.addComponent("belt-idler",
      TimingPulley(GT2, 20, 8, 6),
      AssemblyFrames.translation(0, 0, 444));
    final beltState = AssemblyState(assembly.definition());
    assembly.addMemberConnector("pulley",
      "beltWrap",
      AssemblyFrames.inverse(beltState.worldPose("pulley")));
    assembly.addMemberConnector("slider",
      "beltClamp",
      AssemblyFrames.compose(AssemblyFrames.inverse(beltState.worldPose("slider")),
      AssemblyFrames.translation(0, -belt.wraps()[0].radius, 222)));
    assembly.addBeltPath({
      belt: "belt-part",
      clamp: {instanceId: "slider", connectorName: "beltClamp"},
      wraps: [{instanceId: "pulley", connectorName: "beltWrap"}, {instanceId: "belt-idler", connectorName: "front"}]
    });
    assembly.addTransmission("belt", "slide", "pulley-turn", Transmission.TimingBelt("belt-part", "pulley"), Same);
    final run = belt.strands()[0];
    final delta = belt.clampDistance(0, 222, run.startY) - belt.anchorDistance(0, belt.anchorPhase(0));
    final a = delta - belt.length * Math.floor(delta / belt.length);
    final attachedStiffness = 2500 * 6 * (1 / a + 1 / (belt.length - a));
    final withBelt = definition(assembly);
    final beltCouplings = withBelt.couplings;
    if (beltCouplings == null) throw "Missing couplings";
    final beltCoupling = beltCouplings[1];
    final beltStiffness = beltCoupling.stiffness;
    final beltDrag = beltCoupling.drag;
    final beltBacklash = beltCoupling.backlash;
    near(beltStiffness ?? 0, attachedStiffness, "the belt's stiffness reaches its coupling");
    near(beltDrag ?? 0, TimingBelt.DEFAULT_DRAG, "with a belt's drag");
    if (beltBacklash != null) throw "A belt has no backlash";

    function changed(memberId:String, field:String, value:SavedValue):MachineAssembly {
      final baseDescription:MachineAssemblyDescription =
        JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(assembly.describe())).unwrap();
      final dm = baseDescription.machine;
      final updatedDescription:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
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
    final incompatible = changed("nut", "pitch", SavedValue.Number(3));
    final incompatibleErrors = [for (item in incompatible.check().items) if (item.severity == Error) item.message];
    if (incompatibleErrors.length == 0 || !incompatibleErrors[0].contains("update the nut")) {
      throw "An incompatible nut rebuilds with an actionable transmission diagnostic: "
        + incompatibleErrors.join("; ");
    }
    final unresolvedIncluded = MachineAssembly();
    unresolvedIncluded.include("bad", incompatible);
    if (!unresolvedIncluded.check().hasErrors()) throw "Including an unresolved transmission retains its diagnostic";
    final edited = changed("belt-part", "width", SavedValue.Number(12));
    if (edited.check().warnings().length == 0 || !edited.check().warnings().join(" ").contains("belt"))
      throw "A rebuilt coupling warns about the transmission whose stored snapshot changed";
    var readOnly = false;
    try assembly.addCoupling("belt",
      "turn", "pulley-turn", 2) catch (error:Exception) readOnly = '$error'.contains("read-only");
    if (!readOnly) throw "A transmission-owned coupling must reject edits by id";
    near(term(changed("belt-part", "width", SavedValue.Number(12)), "belt").stiffness,
      2 * attachedStiffness,
      "rebuilt belt stiffness follows its width");
    if (!changed("belt-part", "centreDistance",
      SavedValue.Number(888)).check().hasErrors()) {
      throw "A belt length edit requires matching wrap attachments";
    }
    final plain = term(changed("nut", "kind", SavedValue.Token("PlainBronze")), "lead");
    near(plain.backlash, 0.15, "a changed nut kind changes backlash");
    near(plain.drag, 0.01, "a changed nut kind changes drag");
    final ball = term(changed("nut", "kind", SavedValue.Token("BallNut")), "lead");
    near(ball.efficiency, 0.9, "a changed ball nut changes efficiency");
    near(ball.backlash, 0.01, "a changed ball nut changes backlash");
    near(turnLimit(definition(changed("screw", "length", SavedValue.Number(300)))),
      cap * 4,
      "a changed screw length recomputes its critical speed");
    final beltDocument = Document();
    final beltRoot = MachineAssemblyDocuments.defineAssembly(beltDocument, assembly);
    for (element in beltDocument.allElements()) {
      final id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "belt-part")
        (element as? InstanceElement ?? throw "The belt part is not a document instance").setOverride("width", 12);
    }
    near(term(MachineAssemblyDocuments.rebuildAssembly(beltDocument.element(beltRoot.id)), "belt").stiffness,
      2 * attachedStiffness,
      "a document belt edit recomputes stiffness");
    beltDocument.close();
    final nested = MachineAssembly();
    nested.include("unit", assembly);
    near(term(nested, "unit/belt").stiffness, attachedStiffness, "an included belt keeps its stiffness");
    near(term(nested, "unit/lead").backlash, 0.05, "an included nut keeps its backlash");
    final restored = MachineAssembly.decode(nested.encode());
    near(term(restored.subassemblies()[0].assembly, "belt").stiffness,
      attachedStiffness,
      "a reconstructed included assembly resolves its belt");
    assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, State(1.0));
    near(term(MachineAssembly.decode(assembly.encode()), "lead").dampingRatio,
      1.0,
      "non-belt transmission damping survives saved assembly reconstruction");
    var invalidDamping = false;
    try assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, State(-1.0))
    catch (error:Exception) invalidDamping = '$error'.contains("damping ratio");
    if (!invalidDamping) throw "Negative transmission damping was accepted";
    near(term(assembly, "lead").dampingRatio, 1.0, "a rejected damping edit leaves the drive unchanged");
    assembly.setTransmissionOverrides("lead", Leave, Leave, Leave, Clear);
    if (term(assembly, "lead").dampingRatio != null) throw "Clearing stated screw damping restores its default";
    assembly.setTransmissionOverrides("belt", State(123), State(0.2), State(0.01));
    final measured = term(changed("belt-part", "width", SavedValue.Number(12)), "belt");
    near(measured.stiffness, 123, "a stated stiffness survives a part edit");
    near(measured.backlash, 0.2, "a stated backlash survives a part edit");
    near(measured.drag, 0.01, "a stated drag survives a part edit");
    if (measured.assumed == null || measured.assumed.contains("belt stiffness")
      || measured.assumed.contains("belt drag") || !measured.assumed.contains("belt efficiency")) {
      throw "Stated overrides remove only their own assumption labels";
    }

    assembly.setTransmissionOverrides("belt", Clear);
    near(term(assembly, "belt").backlash, 0.2, "clearing stiffness leaves stated backlash alone");
    near(term(assembly, "belt").drag, 0.01, "clearing stiffness leaves stated drag alone");
    assembly.setTransmissionOverrides("belt", Leave, Clear, Clear);
    near(term(assembly, "belt").stiffness, attachedStiffness, "clearing an override resolves the part again");
    final beltAssumed = term(assembly, "belt").assumed;
    if (beltAssumed == null
      || !beltAssumed.contains("belt stiffness")) {
      throw "Clearing overrides restores part provenance";
    }
    assembly.addCoupling("plain", "turn", "pulley-turn", 2, {
      offset: 0,
      efficiency: 0.8,
      stiffness: 1000,
      backlash: 0.03,
      drag: 0.001,
      assumed: ["plain compliance"]
    });
    assembly.addComponent("chain-sprocket", materia.machine.motion.transmission.Sprocket.forChain("ANSI40", 20, 6, 5));
    final chainDescription = assembly.describe();
    for (i in 0...chainDescription.machine.transmissions.length) {
      final record = chainDescription.machine.transmissions[i];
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
    final badChain = MachineAssembly.fromDescription(chainDescription);
    final chainErrors = [for (item in badChain.check().items) if (item.code == "transmission.parts") item.message];
    if (chainErrors.length != 1 || !chainErrors[0].contains("not a roller chain"))
      throw "A non-chain member rebuilds with a named chain repair diagnostic";
    final plainSaved = term(MachineAssembly.decode(assembly.encode()), "plain");
    near(plainSaved.efficiency, 0.8, "a plain coupling keeps its efficiency through the frozen schema");
    near(plainSaved.stiffness, 1000, "a plain coupling keeps its stiffness through the frozen schema");
    if (plainSaved.assumed == null || !plainSaved.assumed.contains("plain compliance"))
      throw "The frozen schema retains a plain coupling's assumptions";

    final gearA = SpurGear(1, 20, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0.1);
    final gearB = SpurGear(1, 40, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0.2);
    near(GearPair.relation(gearA, gearB, 1).backlash,
      0.03,
      "gear tangential backlash becomes driver radians");
    final rack = materia.machine.motion.transmission.Rack(1, 20, 6, SpurGear.STANDARD_PRESSURE_ANGLE, null, 0.05);
    near(materia.machine.motion.transmission.Rack.relation(gearA, rack, 1).backlash,
      0.15,
      "rack and pinion clearances add in millimetres");
    near(materia.machine.motion.transmission.Rack.relation(gearA, null, 1).backlash,
      0.1,
      "an unmodelled rack still carries the pinion allowance");

  }
}

/** A disconnected feed-through models an electrical edit without inventing a supply voltage. */
private class TestPowerPass extends materia.machine.component.MachineComponent {
  public function new() {
    super("TEST-POWER-PASS", "electrical feed-through");
    addPort({
      name: "input",
      kind: materia.machine.component.PortKind.ElectricalPower,
      role: materia.machine.component.PortRole.Consumer,
      iface: Unspecified,
      required: true
    });
    addPort({
      name: "output",
      kind: materia.machine.component.PortKind.ElectricalPower,
      role: materia.machine.component.PortRole.Supply,
      iface: Unspecified,
      required: false
    });
    addBridge("input", "output");
  }
}
