import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumberLint;
import materia.machine.hobbing.Hob;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.testing.SupplierCadAvailability;

private class NumberedTestPart extends MachineComponent {
  static var recipe:Null<ComponentType>;
  public function new(final size:Float) {
    super("TEST-UNUSED", "Test part", "steel");
  }
  public static function recipeType():ComponentType {
    if (recipe == null) {
      recipe = ComponentType("test.numbered", [ComponentRecipeSupport.length("size", 10)],
        v -> NumberedTestPart(v.number("size")))
        .numbered(v -> 'PART-${Dimension.format(v.number("size"))}');
    }
    return recipe;
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("size", size)
    .setToken("material", materialSpec());
}

class PartNumberKeyTests {
  public static function main():Void run();
  public static function run():Void {
    if (materia.machine.component.PartNumbers.exactKey({x: 1, y: 0.0})
      != materia.machine.component.PartNumbers.exactKey({y: -0.0, x: 1.0})
      || materia.machine.component.PartNumbers.exactKey({size: 1.000001})
      == materia.machine.component.PartNumbers.exactKey({size: 1.000002})) {
      throw "Exact defining keys must normalize record order and zero while preserving dimensions";
    }
    final customFine = materia.machine.standard.SocketHeadCapScrew.lowHead("M8", 25.000001);
    final customOther = materia.machine.standard.SocketHeadCapScrew.lowHead("M8", 25.000002);
    final customAgain = materia.machine.standard.SocketHeadCapScrew.lowHead("M8", 25.000001);
    if (customFine.designation == customOther.designation || customFine.designation != customAgain.designation
      || customFine.bom.partNumber != customFine.designation
      || PartNumberLint.problems(customFine.designation).length != 0) {
      throw "Custom fastener numbers must preserve exact dimensions and stable BOM identity";
    }
    final sourceDefaults = [
      "machinekit.structural.cast-in-steel-insert",
      "machinekit.structural.linear-mount-nut-cassette",
      "machinekit.tooling.source-casting"
    ];
    var defaultCount = 0;
    final defaultFailures:Array<String> = [];
    final namingRegistry = materia.machine.component.MachineKitComponents.standard();
    materia.machine.control.ControlComponents.register(namingRegistry);
    materia.machine.enclosure.cover.CoverComponents.register(namingRegistry);
    materia.machine.enclosure.EnclosureComponents.register(namingRegistry);
    materia.machine.extrusion.ExtrusionComponents.register(namingRegistry);
    materia.machine.foam.FoamComponents.register(namingRegistry);
    materia.machine.hmi.HmiComponents.register(namingRegistry);
    materia.machine.hobbing.HobbingComponents.register(namingRegistry);
    materia.machine.fluid.hydraulic.HydraulicComponents.register(namingRegistry);
    materia.machine.milling.MillingComponents.register(namingRegistry);
    materia.machine.hmi.pendant.PendantComponents.register(namingRegistry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(namingRegistry);
    materia.machine.pressbrake.PressBrakeComponents.register(namingRegistry);
    materia.machine.printing.PrintingComponents.register(namingRegistry);
    materia.machine.robotics.RoboticsComponents.register(namingRegistry);
    materia.machine.milling.routing.RoutingComponents.register(namingRegistry);
    materia.machine.structural.StructuralComponents.register(namingRegistry);
    materia.machine.tooling.ToolingComponents.register(namingRegistry);
    materia.machine.control.vision.VisionComponents.register(namingRegistry);
    for (type in namingRegistry.all()) {
      if (sourceDefaults.contains(type.id)) continue;
      // Unexpected construction errors, including overlong designations, must fail the gate.
      try {
        final component = type.create();
        if (component.designation.byteLength() > PartNumberLint.MAX_LENGTH)
          defaultFailures.push('Recipe ${type.id} has an overlong designation: ${component.designation}');
        final problems = PartNumberLint.problems(component.bom.partNumber);
        if (problems.length > 0) defaultFailures.push('Recipe ${type.id} part number: ${problems.join(", ")}');
        defaultCount++;
      } catch (error:Exception) defaultFailures.push('Recipe ${type.id}: ' + '$error');
    }
    if (defaultFailures.length > 0) throw defaultFailures.join("; ");
    if (defaultCount == 0) throw "Default recipe naming gate checked no components";
    println('Recipe naming gate: $defaultCount defaults passed');

    final atCap = "A".padStart(PartNumberLint.MAX_LENGTH, "A");
    final capPart = materia.machine.gantry.GantryParts.GantryPlate(atCap, "cap boundary", 10, 10, 2);
    if (capPart.designation != atCap) throw "A designation at the cap must remain unchanged";
    var capRejected = false;
    try materia.machine.gantry.GantryParts.GantryPlate(atCap + "A", "cap rejection", 10, 10, 2)
    catch (error:Exception) {
      if (!'$error'.contains("Designation exceeds")) throw error;
      capRejected = true;
    }
    if (!capRejected) throw "Component construction must enforce the designation cap";
    if (PartNumberLint.problems(atCap).length != 0 || PartNumberLint.problems(atCap + "A").length == 0)
      throw "Part-number lint must enforce the exact length boundary";
    final longRole = "SEAT".padStart(100, "LONG-ROLE-");
    final compact = materia.machine.component.PartNumbers.geometry("BRACKET", longRole, "exact-input-a");
    if (compact.byteLength() > PartNumberLint.MAX_LENGTH || PartNumberLint.problems(compact).length != 0
      || compact != materia.machine.component.PartNumbers.geometry("BRACKET", longRole, "exact-input-a")
      || compact == materia.machine.component.PartNumbers.geometry("BRACKET", longRole, "exact-input-b")) {
      throw "Geometry numbers must be bounded, stable and distinguish defining inputs";
    }
    final readableA = "MOLD-" + "A".padStart(60, "CORE-");
    final readableB = "MOLD-" + "B".padStart(60, "CORE-");
    final boundedA = materia.machine.component.PartNumbers.bounded(readableA);
    if (materia.machine.component.PartNumbers.bounded(atCap) != atCap
      || boundedA.byteLength() > PartNumberLint.MAX_LENGTH
      || !boundedA.startsWith("MOLD-CORE-")
      || boundedA != materia.machine.component.PartNumbers.bounded(readableA)
      || boundedA == materia.machine.component.PartNumbers.bounded(readableB)) {
      throw "Bounded numbers keep what fits, keep their readable start and distinguish what differed";
    }
    final bracketA:materia.machine.structural.BlockBracket.BracketBlock = {
      min: [0.0, 0.0, 0.0],
      max: [10.0, 10.0, 10.0]
    };
    final bracketB:materia.machine.structural.BlockBracket.BracketBlock = {
      min: [10.0, 0.0, 0.0],
      max: [20.0, 10.0, 10.0]
    };
    final original = materia.machine.structural.BlockBracket("seat", [bracketA, bracketB]);
    final reordered = materia.machine.structural.BlockBracket("seat", [bracketB, bracketA]);
    final changed = materia.machine.structural.BlockBracket("seat", [
      bracketA,
      {min: [10.0, 0.0, 0.0], max: [20.000001, 10.0, 10.0]}
    ]);
    if (original.designation != reordered.designation || original.bom.partNumber != reordered.bom.partNumber
      || original.bom.valuesKey != reordered.bom.valuesKey || original.bom.fingerprint != reordered.bom.fingerprint
      || original.designation == changed.designation || original.bom.partNumber == changed.bom.partNumber) {
      throw "Bracket identity must preserve reordering and distinguish exact geometry";
    }

    final plate = materia.machine.gantry.GantryParts.GantryPlate("TEST-MOTORXPLATE", "test motor mount", 80, 80, 6);
    final changedPlate = materia.machine.gantry.GantryParts.GantryPlate("TEST-MOTORXPLATE", "test motor mount", 81, 80,
      6);
    final otherDesign = materia.machine.gantry.GantryParts.GantryPlate("OTHER-MOTORXPLATE", "test motor mount", 80, 80,
      6);
    if (plate.bom.partNumber != changedPlate.bom.partNumber || plate.bom.fingerprint == null
      || plate.bom.fingerprint == changedPlate.bom.fingerprint || plate.bom.partNumber == otherDesign.bom.partNumber) {
      throw "A gantry drawing must be stable across dimensions and scoped to its design";
    }
    final cover = materia.machine.robotics.CobotLinkCover("CB850-LINKCOVER2", 100, 40);
    final changedCover = materia.machine.robotics.CobotLinkCover("CB850-LINKCOVER2", 101, 40);
    if (cover.bom.partNumber != changedCover.bom.partNumber || cover.bom.fingerprint == null
      || cover.bom.fingerprint == changedCover.bom.fingerprint) {
      throw "A cobot cover drawing must retain its number when its geometry changes";
    }
    final nozzle = materia.machine.welding.WeldingTorchNozzle(45);
    final changedNozzle = materia.machine.welding.WeldingTorchNozzle(46);
    if (nozzle.bom.fingerprint == null || nozzle.bom.fingerprint == changedNozzle.bom.fingerprint)
      throw "Included torch pieces must fingerprint their selection inputs";
    final a = NumberedTestPart(10);
    final b = NumberedTestPart(10.0001);
    if (a.bom.partNumber != "PART-10" || b.bom.partNumber != "PART-10")
      throw "Part numbers must be derived from resolved recipe values";
    if (a.bom.valuesKey == b.bom.valuesKey || a.geometryKey(Preview) == b.geometryKey(Preview))
      throw "Recipe keys must preserve changes below display precision";
    if (a.bom.fingerprint == null || a.bom.fingerprint == b.bom.fingerprint)
      throw "Recipe fingerprints must change with exact geometry inputs";
    final revision = materia.machine.component.BomRevision.fingerprint("test-key", 1);
    if (revision == materia.machine.component.BomRevision.fingerprint("test-key", 2)
      || revision != materia.machine.component.BomRevision.fingerprint("test-key", 1)) {
      throw "Generator versions must change stable fingerprints";
    }
    if (PartNumberLint.problems(a.bom.partNumber).length != 0
      || PartNumberLint.problems("test|size:10").length == 0
      || PartNumberLint.problems("PART-null").length == 0
      || PartNumberLint.problems("PART-1.23456").length == 0
      || PartNumberLint.problems("PART-1.23456MM").length == 0
      || PartNumberLint.problems("PART-D1.23456").length == 0
      || PartNumberLint.problems("10.08.02.00203").length != 0) {
      throw "Part-number lint must report invalid identities";
    }
    final rail = materia.machine.motion.LinearRail.metric("HGH15CA", 420, materia.machine.motion.LinearRail.NOMINAL);
    final measured = materia.machine.motion.LinearRail.metric("HGH15CA", 420,
      materia.machine.motion.LinearRail.MEASURED);
    if (rail.bom.partNumber != "HGR15R-420-HGH15CA" || measured.bom.partNumber != rail.bom.partNumber
      || rail.bom.valuesKey != measured.bom.valuesKey) {
      throw "Rail purchase identity must ignore drawing fidelity";
    }
    if (materia.machine.motion.LinearRailBlock.metric("HGH15CA").bom.partNumber != "HGH15CA"
      || materia.machine.motion.ScrewSupportUnit.bk12().bom.partNumber != "BK12"
      || materia.machine.motion.BallScrew(400).bom.partNumber != "SFU1605-L400-J50-UNSPEC"
      || materia.machine.motion.BallNut().bom.partNumber != "SFU1605-NUT-PRELOAD") {
      throw "Catalogue identities must come from recipe values";
    }
    final pulley = materia.machine.motion.transmission.TimingPulley(HTD5M, 20, 8, 15);
    final otherPulley = materia.machine.motion.transmission.TimingPulley(HTD5M, 20, 10, 15);
    if (pulley.bom.partNumber != "PULLEY-HTD5M-20T-B8-W15" || pulley.bom.partNumber == otherPulley.bom.partNumber)
      throw "Pulley identity must include its profile, tooth count, bore and width";
    final customPulley = materia.machine.motion.transmission.TimingPulley.customRecipeType().create().bom.partNumber;
    if (customPulley != "PULLEY-CUSTOM-P2-D0.254-20T-B5-W6" || PartNumberLint.problems(customPulley).length != 0)
      throw "Custom pulley identity must describe its pitch and pitch-line differential";
    final standardSprocket = materia.machine.motion.transmission.Sprocket.chainRecipeType().create().bom.partNumber;
    final genericSprocket = materia.machine.motion.transmission.Sprocket.genericRecipeType().create().bom.partNumber;
    if (standardSprocket != "SPROCKET-ANSI25-20T-B8-W5"
      || genericSprocket != "SPROCKET-ASSUMED-P6.35-20T-B8-W5-R3.969"
      || PartNumberLint.problems(standardSprocket).length != 0 || PartNumberLint.problems(genericSprocket).length != 0)
      {
      throw "Sprocket identities must describe their chain or pitch and roller dimensions";
    }
    final beltA = materia.machine.motion.transmission.TimingBelt.twoPulley(GT2, 20, 20, 100, 6);
    final beltB = materia.machine.motion.transmission.TimingBelt.twoPulley(GT2, 20, 20, 100.1, 6);
    if (beltA.bom.partNumber != "BELT-GT2-120T-W6" || beltA.bom.partNumber != beltB.bom.partNumber
      || beltA.bom.valuesKey != beltB.bom.valuesKey || beltA.geometryKey(Preview) == beltB.geometryKey(Preview)) {
      throw "Belt purchase identity must ignore layout while geometry keys retain it";
    }
    final belts = materia.machine.component.Bom();
    belts.addComponent(beltA);
    belts.addComponent(beltB);
    if (belts.lines().length != 1 || belts.lines()[0].quantity != 2) throw "Equivalent belts must roll up";
    for (teeth in [12, 16, 24, 36]) {
      final unequal = materia.machine.motion.transmission.TimingBelt.twoPulley(HTD5M, 20, teeth, 150, 15);
      if (unequal.bom.partNumber != 'BELT-HTD5M-${unequal.teeth}T-W15')
        throw "Value-only belt tooth count must match the physical pitch loop";
    }
    final drawingScrew = materia.machine.motion.HzMotionDrawingScrew.recipeType();
    final bk12 = drawingScrew.create().bom.partNumber;
    final bk15 = drawingScrew.create(ComponentValues().setToken("endProfile", "BK15")).bom.partNumber;
    if (bk12 != "HZMOTION-DRAWING-BK12-L400" || bk15 != "HZMOTION-DRAWING-BK15-L400"
      || PartNumberLint.problems(bk12).length != 0 || PartNumberLint.problems(bk15).length != 0) {
      throw 'Screw end study identities: $bk12, $bk15';
    }
    final leadScrew = materia.machine.motion.LeadScrew.recipeType().create().bom.partNumber;
    final leadNut = materia.machine.motion.LeadScrewNut.recipeType().create().bom.partNumber;
    if (leadScrew != "SCREW-TR-D8-P2-S1-RH-L100" || leadNut != "NUT-TR-D8-P2-S1-RH-ANTI-4F"
      || PartNumberLint.problems(leadScrew).length != 0 || PartNumberLint.problems(leadNut).length != 0) {
      throw "Lead screw and nut identities must describe the thread and interface";
    }
    final ballValues = ComponentValues().setToken("family", "Ball").setNumber("screwDiameter", 16)
      .setNumber("pitch", 5).setNumber("raceRootDiameter", 13);
    final ballScrew = materia.machine.motion.LeadScrew.recipeType().create(ballValues).bom.partNumber;
    ballValues.setNumber("raceRootDiameter", 14);
    final otherRace = materia.machine.motion.LeadScrew.recipeType().create(ballValues).bom.partNumber;
    if (ballScrew != "SCREW-BALL-D16-P5-S1-RH-R13-L100" || ballScrew == otherRace)
      throw "Ball screw identity must retain the specified race root";
    ballValues.setNumber("raceRootDiameter", 13).setToken("kind", "BallNut");
    final bronzeBallNut = materia.machine.motion.LeadScrewNut.recipeType().create(ballValues);
    final steelBallNut = materia.machine.motion.LeadScrewNut.recipeType().create(ballValues);
    steelBallNut.setMaterial("steel");
    if (steelBallNut.bom.partNumber != "NUT-BALL-D16-P5-S1-RH-R13-BALL-4F-STEEL"
      || bronzeBallNut.bom.partNumber == steelBallNut.bom.partNumber
      || PartNumberLint.problems(steelBallNut.bom.partNumber).length != 0) {
      throw "A ball nut's selected material must be represented in its purchase identity";
    }
    ballValues.setNumber("pitch", 10).setToken("material", "steel");
    final routerNut = materia.machine.motion.LeadScrewNut.recipeType().create(ballValues).bom.partNumber;
    if (routerNut != "NUT-BALL-D16-P10-S1-RH-R13-BALL-4F-STEEL" || PartNumberLint.problems(routerNut).length != 0)
      throw 'The sheet router ball nut must retain a valid material-specific identity: $routerNut';
    final axisServo = materia.machine.motion.AxisServoMotor("GENERIC-HV-SERVO-750W");
    final servo = materia.machine.motion.ServoMotor.model("GENERIC-HV-SERVO-750W");
    if (axisServo.bom.partNumber != "SERVO-ASSUMED-HV-SERVO-750W" || axisServo.bom.partNumber != servo.bom.partNumber
      || PartNumberLint.problems(axisServo.bom.partNumber).length != 0) {
      throw "Generic servo representations must use the same assumed identity";
    }
    final servos = materia.machine.component.Bom();
    servos.addComponent(axisServo);
    servos.addComponent(servo);
    if (servos.lines().length != 1 || servos.lines()[0].quantity != 2)
      throw "Servo representations must roll up to the same purchase";
    final bushing = materia.machine.standard.Bushing.recipeType().create().bom.partNumber;
    final screw = materia.machine.standard.SocketSetScrew.recipeType().create().bom.partNumber;
    final flange = materia.machine.standard.HexFlangeBolt.recipeType().create().bom.partNumber;
    final stepper = materia.machine.motion.NemaStepper.frame(17, 48).bom.partNumber;
    final chain = materia.machine.motion.CableChain.recipeType().create().bom.partNumber;
    final vfd = materia.machine.control.power.Vfd.recipeType().create().bom.partNumber;
    if (bushing != "BUSHING-8x12x10" || !screw.startsWith("ISO4026-M6")
      || flange != "ISO4162-F-FULL-HEAD-M6x20-8.8" || stepper != "STEPPER-ASSUMED-NEMA17-L48"
      || chain != "CHAIN-ASSUMED-40x25-R75-L1635.619" || vfd != "VFD-ASSUMED-7500W-400V-18A-400HZ-STO") {
      throw "Values-based standard and assumed identities must retain their requirements";
    }
    final steelBushing = materia.machine.standard.Bushing.recipeType().create(ComponentValues()
      .setToken("material", "steel")).bom.partNumber;
    if (steelBushing != "BUSHING-8x12x10-MACHINED-STEEL"
      || PartNumberLint.problems(steelBushing).length != 0) {
      throw 'Bushing material must be part of the purchase identity: $steelBushing';
    }
    final gearbox = materia.machine.motion.Gearbox.recipeType().create().bom.partNumber;
    final supply = materia.machine.motion.PowerSupply.recipeType().create().bom.partNumber;
    final adapter = materia.machine.motion.MotorAdapterPlate.recipeType().create().bom.partNumber;
    final retainer = materia.machine.motion.BallScrewRetainer.recipeType().create().bom.partNumber;
    if (gearbox != "GEARBOX-10-0.9-60x40-B8-STATED" || supply != "PSU-ASSUMED-24V10A-120x60x30-1O-0"
      || adapter != "HZMOTION-KK86-80EP-ADAPTER" || retainer != "BALLSCREW-D12-RETAINER-ASSUMED") {
      throw "Gearbox, supply, adapter and retainer identities must use recipe values";
    }
    final cobotSupply = materia.machine.motion.PowerSupply.recipeType().create(ComponentValues()
      .setNumber("voltage", 48).setNumber("current", 150).setInteger("outlets", 6)
      .setNumber("width", 240).setNumber("height", 120).setNumber("depth", 100)
      .setNumber("regenerativePower", 6000)).bom.partNumber;
    if (cobotSupply != "PSU-ASSUMED-48V150A-240x120x100-6O-6000"
      || PartNumberLint.problems(cobotSupply).length != 0) {
      throw 'Cobot power supply identity: $cobotSupply';
    }
    final routerSupply = materia.machine.motion.PowerSupply.recipeType().create(ComponentValues()
      .setNumber("voltage", 560).setNumber("current", 22.38).setInteger("outlets", 4)
      .setNumber("regenerativePower", 9000)).bom.partNumber;
    if (PartNumberLint.problems(routerSupply).length != 0) throw 'Router power supply identity: $routerSupply';
    final shaft = materia.machine.motion.SteppedShaft.recipeType();
    final plainShaft = shaft.create().bom.partNumber;
    final groovedShaft = shaft.create(ComponentValues().setToken("grooves",
      '[{"name":"ringA","z0":2,"width":1.1,"diameter":9.6}]')).bom.partNumber;
    if (plainShaft != "SHAFT-10x100"
      || !std.regex.Regex.compile("^SHAFT-STEPPED-[A-F0-9]{8}$").unwrap().isMatch(groovedShaft)
      || PartNumberLint.problems(groovedShaft).length != 0) {
      throw 'Stepped shaft identities: $plainShaft, $groovedShaft';
    }
    final shiftedShaft = shaft.create(ComponentValues().setToken("grooves",
      '[{"name":"ringA","z0":3,"width":1.1,"diameter":9.6}]')).bom.partNumber;
    final sameShaft = shaft.create(ComponentValues().setToken("grooves",
      '[{"name":"ringA","z0":2,"width":1.1,"diameter":9.6}]')).bom.partNumber;
    if (shiftedShaft == groovedShaft || sameShaft != groovedShaft)
      throw "Shaft numbers must encode defining groove geometry rather than counts";
    final rectifier = materia.machine.control.power.ThreePhaseRectifier.recipeType().create().bom.partNumber;
    if (rectifier != "RECT-ASSUMED-400V-50HZ-20A-4O-8000W" || PartNumberLint.problems(rectifier).length != 0)
      throw "Rectifier identity must include the input and output requirements";
    final air = materia.machine.fluid.pneumatic.AirSupply.recipeType().create().bom.partNumber;
    final valve = materia.machine.fluid.pneumatic.SolenoidValve.recipeType().create().bom.partNumber;
    final fitting = materia.machine.fluid.pneumatic.PushInFitting.recipeType().create().bom.partNumber;
    if (air != "AIR-FRL-ASSUMED-600000PA" || valve != "VALVE-ASSUMED-5/2-SINGLE-NB"
      || fitting != "10.08.02.00203" || PartNumberLint.problems(fitting).length != 0) {
      throw "Pneumatic identities must distinguish requirements from catalogue designations";
    }
    final chainA = materia.machine.gantry.GantryCableChain(materia.machine.motion.CableChain(), "base", "x", "x", 0);
    final chainB = materia.machine.gantry.GantryCableChain(materia.machine.motion.CableChain(), "frame", "y", "y", 100);
    if (chainA.bom.partNumber != chain || chainB.bom.partNumber != chain
      || chainA.bom.valuesKey != chainB.bom.valuesKey) {
      throw "Chain routing must not change its purchase identity";
    }
    final chains = materia.machine.component.Bom();
    chains.addComponent(chainA);
    chains.addComponent(chainB);
    if (chains.lines().length != 1 || chains.lines()[0].quantity != 2) throw "Equivalent routed chains must roll up";
    final electrical = [
      materia.machine.control.power.BrakeResistor.recipeType().create().bom.partNumber,
      materia.machine.control.power.CircuitBreaker.recipeType().create().bom.partNumber,
      materia.machine.control.power.Contactor.recipeType().create().bom.partNumber,
      materia.machine.control.SafetyRelay.recipeType().create().bom.partNumber
    ];
    final expected = [
      "BRK-RESISTOR-ASSUMED-80OHM-1000W-15000J",
      "BREAKER-ASSUMED-32A-400V-6000A-3P",
      "CONTACTOR-ASSUMED-32A-400V-24V-3P",
      "SAFETY-RELAY-ASSUMED-24V-2S-2I-2D"
    ];
    for (i in 0...electrical.length) {
      if (electrical[i] != expected[i]
        || PartNumberLint.problems(electrical[i]).length != 0) {
        throw 'Electrical identity from recipe values: ${electrical[i]}';
      }
    }
    final routing = [
      materia.machine.milling.routing.AtcSpindle.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.Collet.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.ToolHolder.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.ToolLengthSetter.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.VacuumBlower.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.VacuumZoneValve.recipeType().create().bom.partNumber,
      materia.machine.motion.PlanetaryReducer.recipeType().create().bom.partNumber,
      materia.machine.motion.BrakeServo.recipeType().create().bom.partNumber
    ];
    final routingExpected = [
      "ATC-SPINDLE-ASSUMED-6000W-24000RPM",
      "COLLET-ASSUMED-ER32-8MM",
      "ISO30-ER32-HOLDER-ASSUMED-L60",
      "TOOL-SETTER-ASSUMED-40x60-S5-R0.005",
      "VAC-BLOWER-ASSUMED-5500W-300M3H-25000PA",
      "VAC-VALVE-ASSUMED-50MM-40000PA-300M3H",
      "PLANETARY-ASSUMED-5R-80NM-5AM-19B",
      "SERVO-BRAKE-ASSUMED-400W-2.5NM-35MM"
    ];
    for (i in 0...routing.length) {
      if (routing[i] != routingExpected[i]
        || PartNumberLint.problems(routing[i]).length != 0) {
        throw 'Routing identity from recipe values: ${routing[i]}';
      }
    }
    final pinionMount = materia.machine.motion.transmission.PreloadedPinionMount.recipeType().create().bom.partNumber;
    if (pinionMount != "PIN-MOUNT-ASSUMED-PLATE-700N" || PartNumberLint.problems(pinionMount).length != 0)
      throw 'Pinion-mount identity: $pinionMount';
    final additional = [
      materia.machine.motion.LimitSwitch.recipeType().create().bom.partNumber,
      materia.machine.motion.ProximitySwitch.recipeType().create().bom.partNumber,
      materia.machine.motion.SfuNut.familyRecipeType().create().bom.partNumber,
      materia.machine.motion.SfuDrawingScrew.drawingRecipeType().create().bom.partNumber,
      materia.machine.motion.transmission.HelicalRack.recipeType().create().bom.partNumber,
      materia.machine.motion.transmission.HelicalPinion.recipeType().create().bom.partNumber
    ];
    final additionalExpected = [
      "SWITCH-ASSUMED-ROLLER-MICROSWITCH",
      "SWITCH-ASSUMED-INDUCTIVE-M8",
      "SFU1605-NUT-R13",
      "SFU2005-DRAWING-L500-R16",
      "RACK-ASSUMED-M1.5-20T-W20-H0.341-L",
      "PIN-ASSUMED-M1.5-20T-B14-H0.341-R"
    ];
    for (i in 0...additional.length) {
      if (additional[i] != additionalExpected[i]
        || PartNumberLint.problems(additional[i]).length != 0) {
        throw 'Identity from recipe values: ${additional[i]}';
      }
    }
    final precision = [
      materia.machine.motion.AngularContactBearing.recipeType().create().bom.partNumber,
      materia.machine.motion.CrossedRollerBearing.recipeType().create().bom.partNumber,
      materia.machine.motion.TorqueMotor.recipeType().create().bom.partNumber,
      materia.machine.motion.RotaryEncoderRing.recipeType().create().bom.partNumber,
      materia.machine.fluid.pneumatic.PneumaticCylinder.recipeType().create().bom.partNumber
    ];
    final precisionExpected = [
      "AC-BEARING-ASSUMED-25x62x17-P4",
      "CR-BEARING-ASSUMED-80x120x16-P4",
      "TORQUE-MOTOR-ASSUMED-10NM-30NM",
      "ENCODER-ASSUMED-8388608CPR-100B",
      "ISO6432-25x100-ASSUMED-300MMS"
    ];
    for (i in 0...precision.length) {
      if (precision[i] != precisionExpected[i]
        || PartNumberLint.problems(precision[i]).length != 0) {
        throw 'Precision component identity: ${precision[i]}';
      }
    }
    final printing = [
      materia.machine.printing.Thermistor.recipeType().create().bom.partNumber,
      materia.machine.printing.HeaterCartridge.recipeType().create().bom.partNumber,
      materia.machine.printing.Nozzle.recipeType().create().bom.partNumber,
      materia.machine.printing.Hotend.recipeType().create().bom.partNumber,
      materia.machine.printing.Extruder.recipeType().create().bom.partNumber,
      materia.machine.printing.HeatedBed.recipeType().create().bom.partNumber,
      materia.machine.printing.Fan.recipeType().create().bom.partNumber
    ];
    final printingExpected = [
      "NTC-100K-B3950",
      "CARTRIDGE-6x20-24V-40W",
      "BRASS-M6-0.4",
      "GENERIC-V6-STYLE",
      "GEARED-HOB-7.3",
      "BED-ALU-235-24V-300W",
      "FAN-4010-24V"
    ];
    for (i in 0...printing.length) {
      if (printing[i] != printingExpected[i]
        || PartNumberLint.problems(printing[i]).length != 0) {
        throw 'Printing component identity: ${printing[i]}';
      }
    }
    final controls = [
      materia.machine.hmi.HandWheel.recipeType().create().bom.partNumber,
      materia.machine.hmi.EmergencyStop.recipeType().create().bom.partNumber,
      materia.machine.hmi.RotarySwitch.recipeType().create().bom.partNumber,
      materia.machine.hmi.PushButton.recipeType().create().bom.partNumber,
      materia.machine.hmi.OledModule.recipeType().create().bom.partNumber
    ];
    final controlsExpected = [
      "YUMO-ISM6045-100B",
      "XB2-ES542-1NC",
      "ROTARY-SWITCH-ASSUMED-12POS",
      "PUSHBUTTON-ASSUMED-WHITE-LIT",
      "WAVESHARE-25742"
    ];
    for (i in 0...controls.length) {
      if (controls[i] != controlsExpected[i]
        || PartNumberLint.problems(controls[i]).length != 0) {
        throw 'Operator control identity: ${controls[i]}';
      }
    }
    final controllers = [
      materia.machine.control.CncController.recipeType().create().bom.partNumber,
      materia.machine.control.RobotController.recipeType().create().bom.partNumber,
      materia.machine.control.DigitalSensor.recipeType().create().bom.partNumber,
      materia.machine.control.ThermistorInput.recipeType().create().bom.partNumber
    ];
    final controllersExpected = [
      "CNC-CTRL-ASSUMED-4A-16I-16O-8V",
      "ROBOT-CTRL-ASSUMED-6A-16I-16O-4V",
      "SENSOR-ASSUMED-REED",
      "NTC-ADC-ASSUMED-2CH-4700R-3.3V"
    ];
    for (i in 0...controllers.length) {
      if (controllers[i] != controllersExpected[i]
        || PartNumberLint.problems(controllers[i]).length != 0) {
        throw 'Controller identity: ${controllers[i]}';
      }
    }
    final source = materia.machine.tooling.ToolingSourceCasting.fromInput({
      id: "recipe-unit-sample", revision: 1,
      lengthUnit: materia.tooling.ToolingEnums.ToolingLengthUnit.Millimetres,
      datumScheme: null, interfaces: [], interfaceContext: null, postCureInserts: [], liftingPoints: [],
      envelope: [{
        id: "body",
        height: 1,
        pose: materia.assembly.AssemblyFrames.identity(),
        profile: [{x: -0.5, y: -0.5}, {x: 0.5, y: -0.5}, {x: 0.5, y: 0.5}, {x: -0.5, y: 0.5}]
      }],
      features: [], inserts: []
    }).bom.partNumber;
    if (source != "CASTING-RECIPE-UNIT-SAMPLE" || PartNumberLint.problems(source).length != 0)
      throw 'Source casting identity: $source';
    final toolingPanel = materia.machine.tooling.ToolingPanel.recipeType().create().bom.partNumber;
    final toolingVolume = materia.machine.tooling.ToolingVolume.recipeType().create().bom.partNumber;
    if (toolingPanel != "TOOL-PANEL-PANEL" || toolingVolume != "MOLD-FORMER"
      || PartNumberLint.problems(toolingPanel).length != 0 || PartNumberLint.problems(toolingVolume).length != 0) {
      throw 'Tooling drawing identities: $toolingPanel, $toolingVolume';
    }
    final toolingPin = materia.machine.tooling.ToolingPin.recipeType();
    final plainPin = toolingPin.create().bom.partNumber;
    final headedPin = toolingPin.create(ComponentValues().setNumber("headDiameter", 10).setNumber("headLength",
      5)).bom.partNumber;
    if (plainPin != "TOOL-PIN-6x40" || headedPin != "TOOL-PIN-6x40-H10x5"
      || PartNumberLint.problems(plainPin).length != 0 || PartNumberLint.problems(headedPin).length != 0) {
      throw 'Tooling pin identities: $plainPin, $headedPin';
    }
    final pressParts = [
      materia.machine.pressbrake.ToolClamp.recipeType().create().bom.partNumber,
      materia.machine.pressbrake.GaugeFinger.recipeType().create().bom.partNumber,
      materia.machine.pressbrake.ToolSegment.recipeType().create().bom.partNumber,
      materia.machine.pressbrake.ToolSegment.recipeType().create(ComponentValues().setToken("horn",
        "Left")).bom.partNumber
    ];
    final pressExpected = [
      "TOOL-CLAMP-MANUAL-50x40x60",
      "PRESS-GAUGE-FINGER-ASSUMED",
      "TOOL-STRAIGHT-88-R06-L100",
      "TOOL-STRAIGHT-88-R06-L100-L20x25"
    ];
    for (i in 0...pressParts.length) {
      if (pressParts[i] != pressExpected[i]
        || PartNumberLint.problems(pressParts[i]).length != 0) {
        throw 'Press tooling identity: ${pressParts[i]}';
      }
    }
    final pneumaticRod = materia.machine.fluid.FluidCylinderRod.recipeType().create().bom.partNumber;
    final hydraulicRod = materia.machine.fluid.FluidCylinderRod.recipeType()
      .create(ComponentValues().setToken("kind", "Hydraulic").setNumber("diameter", 100).setNumber("length", 190))
      .bom.partNumber;
    if (pneumaticRod != "PNEUMATIC-ROD-10x115" || hydraulicRod != "HYDRAULIC-ROD-100x190"
      || PartNumberLint.problems(pneumaticRod).length != 0 || PartNumberLint.problems(hydraulicRod).length != 0) {
      throw 'Cylinder rod identities: $pneumaticRod, $hydraulicRod';
    }
    final hydraulics = [
      materia.machine.fluid.hydraulic.HydraulicCylinder.recipeType().create().bom.partNumber,
      materia.machine.fluid.hydraulic.HydraulicSupply.recipeType().create().bom.partNumber,
      materia.machine.fluid.hydraulic.HydraulicValve.recipeType().create().bom.partNumber,
      materia.machine.fluid.FluidManifold.recipeType().create(ComponentValues().setToken("kind", "Hydraulic"))
        .bom.partNumber
    ];
    final hydraulicsExpected = [
      "HYD-CYL-ASSUMED-160x100x100",
      "HYD-SUPPLY-ASSUMED-0PA",
      "HYD-VALVE-ASSUMED-4/3-CLOSED",
      "HYD-MANIFOLD-ASSUMED-2OUT"
    ];
    for (i in 0...hydraulics.length) {
      if (hydraulics[i] != hydraulicsExpected[i]
        || PartNumberLint.problems(hydraulics[i]).length != 0) {
        throw 'Hydraulic identity: ${hydraulics[i]}';
      }
    }
    final cutter = materia.machine.milling.FlatEndMill.recipeType().create();
    final retractedCutter =
      materia.machine.milling.FlatEndMill.recipeType().create(ComponentValues().setNumber("stickout",
      30));
    if (cutter.bom.partNumber != "ENDMILL-ASSUMED-D6-F22-S35" || cutter.bom.partNumber == retractedCutter.bom.partNumber
      || PartNumberLint.problems(cutter.bom.partNumber).length != 0) {
      throw "Cutter identity must retain the modeled reach while overall tool length is unknown";
    }
    final spindle = [
      materia.machine.milling.SpindleMotor.recipeType().create().bom.partNumber,
      materia.machine.milling.SpindleCartridge.recipeType().create().bom.partNumber,
      materia.machine.milling.SpindleCartridge.Er20Holder.recipeType().create().bom.partNumber,
      materia.machine.milling.Bt30Cartridge.recipeType().create().bom.partNumber,
      materia.machine.milling.Bt30SpindleMotor.recipeType().create().bom.partNumber
    ];
    final spindleExpected = [
      "SPINDLE-MOTOR-ASSUMED-1100W-LV",
      "SPINDLE-CARTRIDGE-ASSUMED-ER20-D70",
      "HOLDER-ASSUMED-ER20-D6",
      "BT30-CARTRIDGE-ASSUMED-D90",
      "BT30-MOTOR-ASSUMED-2200W-8000RPM"
    ];
    for (i in 0...spindle.length) {
      if (spindle[i] != spindleExpected[i]
        || PartNumberLint.problems(spindle[i]).length != 0) {
        throw 'Spindle identity: ${spindle[i]}';
      }
    }
    final smallCobot = materia.machine.robotics.CobotJoint(0);
    final steelGearbox = smallCobot.gearbox.bom.partNumber;
    if (steelGearbox != "GEARBOX-100-0.85-39x24-B8-ASSUMED-STL" || PartNumberLint.problems(steelGearbox).length != 0)
      throw 'Cobot gearbox material identity: $steelGearbox';
    final robotParts = [
      materia.machine.robotics.GearedArmJoint.recipeType().create().bom.partNumber,
      materia.machine.robotics.EndEffectorPlate.recipeType().create().bom.partNumber,
      materia.machine.robotics.Pedestal.recipeType().create().bom.partNumber,
      materia.machine.robotics.ArmWristFork.recipeType().create().bom.partNumber
    ];
    if (!std.regex.Regex.compile("^ARM-JOINT-GEARED-[A-F0-9]{8}$").unwrap().isMatch(robotParts[0]))
      throw "Bounded geared housing number";
    final robotExpected = [robotParts[0], "EOAT-40-4-12-65-4M5", "PEDESTAL-F40-D60-L150", "ARM-FORK-60x70-W8-D24"];
    for (i in 0...robotParts.length) {
      if (robotParts[i] != robotExpected[i]
        || PartNumberLint.problems(robotParts[i]).length != 0) {
        throw 'Robot part identity: ${robotParts[i]}';
      }
    }
    final cobot = materia.machine.robotics.CobotJoint.moduleRecipeType().create().bom.partNumber;
    if (cobot != "COBOT-ASSUMED-S2-180DPS-P0-NN" || PartNumberLint.problems(cobot).length != 0)
      throw 'Cobot joint identity: $cobot';
    final finger = materia.machine.robotics.OffsetGripperFinger.family().recipe;
    final leftFinger = finger.create().bom.partNumber;
    final rightFinger = finger.create(ComponentValues().setToken("side", "right").setToken("variant",
      "sls-pa12")).bom.partNumber;
    if (leftFinger != "OFFSET-FINGER-L-CNC-ALUMINIUM" || rightFinger != "OFFSET-FINGER-R-SLS-PA12"
      || PartNumberLint.problems(leftFinger).length != 0 || PartNumberLint.problems(rightFinger).length != 0) {
      throw 'Finger manufacturing variant identities: $leftFinger, $rightFinger';
    }
    final flangeType = materia.machine.robotics.RobotFlange.recipeType();
    final robotFlangeNumber = flangeType.create().bom.partNumber;
    final nonstandardFlange = flangeType.create(ComponentValues().setInteger("boltCount", 3)).bom.partNumber;
    if (robotFlangeNumber != "ISO9409-STYLE-40-4-M6" || nonstandardFlange != "FLANGE-40-3-M6"
      || PartNumberLint.problems(robotFlangeNumber).length != 0
      || PartNumberLint.problems(nonstandardFlange).length != 0) {
      throw 'Robot flange identities: $robotFlangeNumber, $nonstandardFlange';
    }
    final millParts = [
      materia.machine.milling.MillMotorCover.recipeType().create().bom.partNumber,
      materia.machine.milling.MillZBearingPlate.recipeType().create().bom.partNumber,
      materia.machine.milling.MillScrewPedestal.recipeType().create().bom.partNumber,
      materia.machine.milling.MillServoMount.recipeType().create().bom.partNumber,
      materia.machine.milling.MillDriveHatch.recipeType().create().bom.partNumber
    ];
    final millPartsExpected = [
      "MILL-MOTOR-HOOD",
      "MILL-Z-BEARING-PLATE",
      "MILL-SCREW-PEDESTAL",
      "MILL-SERVO-MOUNT",
      "MILL-Y-DRIVE-HATCH"
    ];
    for (i in 0...millParts.length) {
      if (millParts[i] != millPartsExpected[i]
        || PartNumberLint.problems(millParts[i]).length != 0) {
        throw 'Mill recipe identity: ${millParts[i]}';
      }
    }
    final moreMillParts = [
      materia.machine.milling.MillZCarriage.recipeType().create().bom.partNumber,
      materia.machine.milling.MillZHead.recipeType().create().bom.partNumber,
      materia.machine.milling.MillCrossSaddle.recipeType().create().bom.partNumber,
      materia.machine.milling.MillSupportTray.recipeType().create().bom.partNumber,
      materia.machine.milling.MillBallNutBracket.recipeType().create().bom.partNumber,
      materia.machine.milling.MillZCouplingGuard.recipeType().create().bom.partNumber,
      materia.machine.milling.MillZDriveAdapter.recipeType().create().bom.partNumber,
      materia.machine.milling.MillZMotorStand.recipeType().create().bom.partNumber
    ];
    final moreMillExpected = [
      "MILL-Z-CARRIAGE",
      "MILL-Z-RIBBED-HEAD",
      "MILL-CROSS-SADDLE",
      "MILL-SUPPORT-TRAY",
      "MILL-BALL-NUT-BRACKET",
      "MILL-Z-COUPLING-GUARD",
      "MILL-Z-DRIVE-ADAPTER",
      "MILL-Z-MOTOR-STAND"
    ];
    for (i in 0...moreMillParts.length) {
      if (moreMillParts[i] != moreMillExpected[i]
        || PartNumberLint.problems(moreMillParts[i]).length != 0) {
        throw 'Mill recipe identity: ${moreMillParts[i]}';
      }
    }
    final zppType = materia.machine.milling.ZppComponent.recipeType();
    final zppBody = zppType.create().bom.partNumber;
    final zppJaw = zppType.create(ComponentValues().setToken("role", "ar-negative-soft-jaw")).bom.partNumber;
    if (zppBody != "ZPP-CV15075-BODY" || zppJaw != "ZPP-AR155-I-AR-NEGATIVE-SOFT-JAW"
      || PartNumberLint.problems(zppBody).length != 0 || PartNumberLint.problems(zppJaw).length != 0) {
      throw 'ZPP member identities: $zppBody, $zppJaw';
    }
    final panelType = materia.machine.milling.MillPanel.recipeType();
    final steelPanel = panelType.create().bom.partNumber;
    final aluminiumPanel = panelType.create(ComponentValues().setToken("material", "aluminium 6061")).bom.partNumber;
    final toolingBlock = materia.machine.tooling.ToolingBlock.recipeType().create().bom.partNumber;
    if (steelPanel != "MILL-PANEL-100x2x100-MACHINED-STEEL"
      || aluminiumPanel != "MILL-PANEL-100x2x100-ALUMINIUM"
      || toolingBlock != "TOOL-BLOCK-100x80x50-NEUTRAL"
      || PartNumberLint.problems(steelPanel).length != 0 || PartNumberLint.problems(aluminiumPanel).length != 0
      || PartNumberLint.problems(toolingBlock).length != 0) {
      throw 'Panel or block identities: $steelPanel, $aluminiumPanel, $toolingBlock';
    }
    final fixture = materia.machine.milling.MillFixtureAdapter.recipeType();
    final fixture82 = fixture.create().bom.partNumber;
    final fixture128 = fixture.create(ComponentValues().setToken("pattern", "128-square")).bom.partNumber;
    if (fixture82 != "MILL-FIXTURE-ADAPTER-82" || fixture128 != "MILL-FIXTURE-ADAPTER-128"
      || PartNumberLint.problems(fixture82).length != 0 || PartNumberLint.problems(fixture128).length != 0) {
      throw 'Fixture adapter identities: $fixture82, $fixture128';
    }
    final casting = materia.machine.milling.MillCasting.recipeType();
    final castingBase = casting.create().bom.partNumber;
    final castingHead = casting.create(ComponentValues().setToken("kind", "Head")).bom.partNumber;
    if (castingBase != "MILL-BASE" || castingHead != "MILL-HEAD"
      || PartNumberLint.problems(castingBase).length != 0 || PartNumberLint.problems(castingHead).length != 0) {
      throw 'Mill casting identities: $castingBase, $castingHead';
    }
    final studyParts = [
      materia.machine.milling.MillPowerDrawbarPart.recipeType().create().bom.partNumber,
      materia.machine.milling.Rke92VisePart.recipeType().create().bom.partNumber,
      materia.machine.milling.MillSpindleDrivePart.recipeType().create().bom.partNumber,
      materia.machine.milling.MillSpindleDrivePart.recipeType("guard").create().bom.partNumber
    ];
    final studyPartsExpected = [
      "BT30-STUDY-DRAWBAR",
      "RKE92-REFERENCE-BODY",
      "MILL-SPINDLE-DRIVE-CARRIER",
      "MILL-SPINDLE-DRIVE-GUARD"
    ];
    for (i in 0...studyParts.length) {
      if (studyParts[i] != studyPartsExpected[i]
        || PartNumberLint.problems(studyParts[i]).length != 0) {
        throw 'Mill study identity: ${studyParts[i]}';
      }
    }
    final driveParts = [
      materia.machine.milling.MillYNutMount.recipeType().create().bom.partNumber,
      materia.machine.milling.MillYDriveSeat.recipeType().create().bom.partNumber,
      materia.machine.milling.MillYDriveSeat.recipeType().create(ComponentValues().setBoolean("floating",
        true)).bom.partNumber,
      materia.machine.milling.MillBeltMotorPlate.recipeType().create().bom.partNumber,
      materia.machine.milling.MillCrossTable.recipeType().create().bom.partNumber
    ];
    final drivePartsExpected = [
      "MILL-Y-NUT-MOUNT",
      "MILL-Y-BK12-C-SEAT",
      "MILL-Y-BF12-SEAT",
      "MILL-X-RETURN-PLATE-ELM2H-0400LA60F",
      "MILL-CROSS-TABLE"
    ];
    for (i in 0...driveParts.length) {
      if (driveParts[i] != drivePartsExpected[i]
        || PartNumberLint.problems(driveParts[i]).length != 0) {
        throw 'Mill drive identity: ${driveParts[i]}';
      }
    }
    final pedestal = materia.machine.milling.MillScrewPedestal.recipeType();
    final pedestalA = pedestal.create();
    final pedestalB = pedestal.create(ComponentValues().setNumber("height", 50));
    if (pedestalA.bom.partNumber != pedestalB.bom.partNumber || pedestalA.bom.valuesKey == pedestalB.bom.valuesKey)
      throw "Changing a mill pedestal dimension retains its declared identity and changes its recipe key";
    final brakePart = materia.machine.motion.ShaftBrakePart.recipeType().create().bom.partNumber;
    final housing = materia.machine.motion.FlangeBearingHousing.recipeType().create().bom.partNumber;
    if (brakePart != "BRAKE-ASSUMED-4NM-B19-SHELL-0" || housing != "FLANGE-HOUSING-608-SLIP"
      || PartNumberLint.problems(brakePart).length != 0 || PartNumberLint.problems(housing).length != 0) {
      throw 'Brake or bearing-housing identity: $brakePart, $housing';
    }
    final foot = materia.machine.structural.LevelingFoot.recipeType().create().bom.partNumber;
    if (foot != "FOOT-ASSUMED-M20-D100-L100" || PartNumberLint.problems(foot).length != 0)
      throw 'Leveling foot identity: $foot';
    final thread = materia.machine.standard.FastenerThreads.metric(20, 2.5);
    final footParts = [
      materia.machine.structural.LevelingFoot.of(Pad(100, 20)).bom.partNumber,
      materia.machine.structural.LevelingFoot.of(Screw(thread, 100, Nominal)).bom.partNumber,
      materia.machine.structural.LevelingFoot.of(Plate(80, 80, 10, 21)).bom.partNumber,
      materia.machine.structural.LevelingFoot.of(Nut(Hexagon(30), 15, thread)).bom.partNumber
    ];
    final footPartsExpected = [
      "FOOT-PAD-ASSUMED-100x20",
      "FOOT-SCREW-ASSUMED-M20-L100",
      "FOOT-PLATE-ASSUMED-80x80x10-D21",
      "FOOT-NUT-ASSUMED-M20-H30x15"
    ];
    for (i in 0...footParts.length) {
      if (footParts[i] != footPartsExpected[i]
        || PartNumberLint.problems(footParts[i]).length != 0) {
        throw 'Leveling foot part identity: ${footParts[i]}';
      }
    }
    final finePanel = materia.machine.enclosure.EnclosurePanel(600.000001, 800);
    final otherPanel = materia.machine.enclosure.EnclosurePanel(600.000002, 800);
    final samePanel = materia.machine.enclosure.EnclosurePanel(600.000001, 800);
    if (finePanel.designation != finePanel.bom.partNumber
      || finePanel.bom.partNumber == otherPanel.bom.partNumber
      || finePanel.bom.partNumber != samePanel.bom.partNumber
      || finePanel.bom.valuesKey != samePanel.bom.valuesKey
      || finePanel.bom.fingerprint != samePanel.bom.fingerprint
      || PartNumberLint.problems(finePanel.bom.partNumber).length != 0) {
      throw "Panel identity must preserve exact dimensions and same-geometry merging";
    }
    final panel = materia.machine.enclosure.EnclosurePanel.recipeType().create().bom.partNumber;
    final cutPanel = materia.machine.enclosure.EnclosureCutPanel.cutRecipeType().create().bom.partNumber;
    if (panel != "P-FR-ACM-4-600x800" || cutPanel != "P-STEEL-2-600x800-R100x100-X0-Z400"
      || PartNumberLint.problems(panel).length != 0 || PartNumberLint.problems(cutPanel).length != 0) {
      throw 'Enclosure panel identities: $panel, $cutPanel';
    }
    final pendantPlate = materia.machine.hmi.pendant.PendantCasePlate.recipeType().create().bom.partNumber;
    if (pendantPlate != "PENDANT-PLATE" || PartNumberLint.problems(pendantPlate).length != 0)
      throw 'Pendant plate identity: $pendantPlate';
    final drawnProfile = materia.machine.structural.ProfileMember.drawingRecipeType().create().bom.partNumber;
    if (drawnProfile != "DRAWN-REF-S20-L100" || PartNumberLint.problems(drawnProfile).length != 0)
      throw 'Drawing-profile identity: $drawnProfile';
    final slotProfile = materia.machine.structural.ProfileMember.tslotRecipeType();
    final steelProfile = slotProfile.create().bom.partNumber;
    final aluminiumProfile = slotProfile.create(ComponentValues().setToken("material",
      "aluminium 6061")).bom.partNumber;
    if (steelProfile != "TSLOT-40-SLOT8-40x40-L100" || aluminiumProfile != "TSLOT-40-SLOT8-40x40-L100-ALUMINIUM"
      || PartNumberLint.problems(steelProfile).length != 0 || PartNumberLint.problems(aluminiumProfile).length != 0) {
      throw 'T-slot profile identities: $steelProfile, $aluminiumProfile';
    }
    final insert = materia.machine.structural.CastInsert.recipeType().create(ComponentValues().setToken("role",
      "generic-mount")).bom.partNumber;
    final cassette = materia.machine.structural.LinearMountNutCassette.recipeType().create(ComponentValues()
      .setToken("sourceFingerprint",
      std.crypto.Sha256.digest(std.bytes.Bytes.ofString("metadata-only; derive production source from MountedElement"))
      .toHex())
      .setToken("stations", '[{"connector":"metadata-example","x":0,"y":0}]')).bom.partNumber;
    if (insert != "CAST-INSERT-RAIL-SEAT" || cassette != "NUT-CASSETTE-M6-END-SERVICE"
      || PartNumberLint.problems(insert).length != 0 || PartNumberLint.problems(cassette).length != 0) {
      throw 'Source-dependent mount identities: $insert, $cassette';
    }
    final insertRecipe = materia.machine.structural.CastInsert.recipeType();
    final leftInsert = insertRecipe.create(ComponentValues().setToken("role", "generic-mount")
      .setToken("partId", "HOBBER-railLeft")).bom.partNumber;
    final rightInsert = insertRecipe.create(ComponentValues().setToken("role", "generic-mount")
      .setToken("partId", "HOBBER-railRight")).bom.partNumber;
    if (leftInsert != "CAST-INSERT-HOBBER-RAILLEFT" || rightInsert != "CAST-INSERT-HOBBER-RAILRIGHT"
      || leftInsert == rightInsert) {
      throw "Source member IDs must distinguish inserts with the same label";
    }
    for (id in ["HOBBER-LIFT-ONE", "HOBBER-COLUMN-LIFT-TWO", "MILL-LIFT-ONE"]) {
      final number = insertRecipe.create(ComponentValues().setToken("role", "lifting-mount")
        .setToken("partId", id)).bom.partNumber;
      if (PartNumberLint.problems(number).length != 0) throw 'Lifting insert identity: $number';
    }
    final hasHobberCad = SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"],
      "PartNumberKeyTests (hobber CAD-derived checks)");
    if (hasHobberCad) {
      var bedSeat = "";
      var columnSeat = "";
      for (row in hobber.HobberSkeleton.reference().foundationInserts("bed")) {
        if (row.id == "railLeft") {
          bedSeat =
            row.part.bom.partNumber;
        }
      }
      for (row in hobber.HobberSkeleton.reference().foundationInserts("column")) {
        if (row.id == "railLeft") {
          columnSeat =
            row.part.bom.partNumber;
        }
      }
      if (bedSeat != "CAST-INSERT-HOBBER-BED-RAILLEFT" || columnSeat != "CAST-INSERT-HOBBER-COLUMN-RAILLEFT"
        || bedSeat == columnSeat) {
        throw "Foundation scope must distinguish repeated local insert IDs";
      }
    }
    final structural = [
      materia.machine.structural.RectTubeMember.recipeType().create().bom.partNumber,
      materia.machine.structural.BlockBracket.recipeType().create().bom.partNumber,
      materia.machine.structural.SlideInSlotNut.recipeType().create().bom.partNumber,
      materia.machine.structural.MineralCasting.recipeType().create().bom.partNumber,
      materia.machine.structural.MountDrilledPlate.recipeType().create().bom.partNumber
    ];
    final structuralExpected = [
      "TUBE-30x30x2-L750",
      "BRACKET-BRACKET-D3BD5D94",
      "SLIDE-M6-15.9x15.5x5.9-R8x1.9",
      "MINERAL-650x550x120",
      "HOST-PAD-100x500x12-MACHINED-STEEL"
    ];
    for (i in 0...structural.length) {
      if (structural[i] != structuralExpected[i]
        || PartNumberLint.problems(structural[i]).length != 0) {
        throw 'Structural identity: ${structural[i]}';
      }
    }
    final leftTube = materia.machine.structural.RectTubeMember(100, 100, 6, 750, null, "RACK-left");
    final rightTube = materia.machine.structural.RectTubeMember(100, 100, 6, 750, null, "RACK-right");
    if (leftTube.bom.partNumber != "TUBE-RACK-LEFT" || rightTube.bom.partNumber != "TUBE-RACK-RIGHT"
      || leftTube.bom.partNumber == rightTube.bom.partNumber) {
      throw "Fabricated tube identities must retain their source member IDs";
    }
    final padRecipe = materia.machine.structural.MountDrilledPlate.recipeType();
    final leftPad = padRecipe.create(ComponentValues().setToken("partId", "RACK-left")).bom.partNumber;
    final rightPad = padRecipe.create(ComponentValues().setToken("partId", "RACK-right")).bom.partNumber;
    if (leftPad != "HOST-PAD-RACK-LEFT" || rightPad != "HOST-PAD-RACK-RIGHT" || leftPad == rightPad)
      throw "Drilled host pads must retain their source member IDs";
    final mountSteel = materia.machine.structural.LinearMountSteel.recipeType();
    final mountParts = [
      mountSteel.create().bom.partNumber,
      mountSteel.create(ComponentValues().setToken("stock", "weldable-mild-steel").setToken("role",
        "adjustment-bar")).bom.partNumber,
      materia.machine.structural.LinearMountCleat.recipeType().create().bom.partNumber,
      materia.machine.structural.LinearMountReplication.recipeType().create().bom.partNumber
    ];
    final cleatRecipe = materia.machine.structural.LinearMountCleat.recipeType();
    final cleatFront = cleatRecipe.create(ComponentValues().setToken("endBias", "front"));
    final cleatBack = cleatRecipe.create(ComponentValues().setToken("endBias", "back"));
    final cleatFine = cleatRecipe.create(ComponentValues().setNumber("height", 32.000001));
    final cleatOther = cleatRecipe.create(ComponentValues().setNumber("height", 32.000002));
    final cleatAgain = cleatRecipe.create(ComponentValues().setNumber("height", 32.000001));
    if (cleatFront.bom.partNumber == cleatBack.bom.partNumber
      || cleatFine.bom.partNumber == cleatOther.bom.partNumber
      || cleatFine.bom.partNumber != cleatAgain.bom.partNumber) {
      throw "Cleat identities must distinguish bias and exact height while remaining stable";
    }
    for (cleat in [cleatFront, cleatBack, cleatFine, cleatOther]) {
      if (cleat.designation != cleat.bom.partNumber || PartNumberLint.problems(cleat.bom.partNumber).length != 0)
        throw "Cleat scene and BOM must share one bounded identity";
    }
    final mountExpected = [
      "LM-C45-RECEIVER-28x500x20",
      "LM-MILD-ADJUSTMENT-BAR-28x500x20",
      "LM-C45-CLEAT-H32-MIDDLE",
      mountParts[3]
    ];
    for (i in 0...mountParts.length) {
      if (mountParts[i] != mountExpected[i]
        || PartNumberLint.problems(mountParts[i]).length != 0) {
        throw 'Mount part identity: ${mountParts[i]}';
      }
    }
    if (!std.regex.Regex.compile("^LM-REPLICATION-[A-F0-9]{8}$").unwrap().isMatch(mountParts[3]))
      throw "Bounded replication geometry identity";
    final replication = materia.machine.structural.LinearMountReplication.recipeType();
    final baseHole = materia.machine.structural.InsertHoles.records(materia.machine.structural.InsertHoles.through(6.6,
      4))[0];
    final holeA:materia.casting.InsertHole = {
      id: "source-a",
      frame: baseHole.frame,
      diameter: baseHole.diameter,
      depth: baseHole.depth,
      extent: baseHole.extent,
      thread: baseHole.thread,
      tapDrill: baseHole.tapDrill,
      threadDepth: baseHole.threadDepth,
      clearanceDiameter: baseHole.clearanceDiameter,
      counterbore: baseHole.counterbore,
      relief: baseHole.relief,
      limits: baseHole.limits
    };
    final firstHole = materia.machine.structural.InsertHoles.fromNeutral([holeA]);
    final holeB:materia.casting.InsertHole = {
      id: "source-b",
      frame: baseHole.frame,
      diameter: baseHole.diameter,
      depth: baseHole.depth,
      extent: baseHole.extent,
      thread: baseHole.thread,
      tapDrill: baseHole.tapDrill,
      threadDepth: baseHole.threadDepth,
      clearanceDiameter: baseHole.clearanceDiameter,
      counterbore: baseHole.counterbore,
      relief: baseHole.relief,
      limits: baseHole.limits
    };
    final secondHole = materia.machine.structural.InsertHoles.fromNeutral([holeB]);
    final holeChanged:materia.casting.InsertHole = {
      id: "source-b",
      frame: AssemblyFrame(0.1, baseHole.frame.y, baseHole.frame.z, baseHole.frame.qx, baseHole.frame.qy,
        baseHole.frame.qz, baseHole.frame.qw),
      diameter: baseHole.diameter,
      depth: baseHole.depth,
      extent: baseHole.extent,
      thread: baseHole.thread,
      tapDrill: baseHole.tapDrill,
      threadDepth: baseHole.threadDepth,
      clearanceDiameter: baseHole.clearanceDiameter,
      counterbore: baseHole.counterbore,
      relief: baseHole.relief,
      limits: baseHole.limits
    };
    final changedHole = materia.machine.structural.InsertHoles.fromNeutral([holeChanged]);
    final replicationA = ComponentValues().setToken("holes", firstHole);
    final replicationB = ComponentValues().setToken("holes", secondHole);
    final replicationChanged = ComponentValues().setToken("holes", changedHole);
    if (replication.key(replicationA) == replication.key(replicationB)
      || replication.bomKey(replicationA) != replication.bomKey(replicationB)
      || replication.bomKey(replicationA) == replication.bomKey(replicationChanged)) {
      throw "Replication purchase identity must ignore source IDs but preserve actual hole geometry";
    }
    final layerA = replication.create(replicationA);
    final layerB = replication.create(replicationB);
    final layerChanged = replication.create(replicationChanged);
    if (layerA.bom.partNumber != layerB.bom.partNumber
      || layerA.bom.partNumber == layerChanged.bom.partNumber
      || layerA.designation != layerA.bom.partNumber) {
      throw "Replication numbers must preserve source-independent merging and distinguish drilling geometry";
    }
    final cassetteType = materia.machine.structural.LinearMountNutCassette.recipeType();
    final cassetteA = ComponentValues().setToken("stations", '[{"connector":"a","x":0,"y":0}]')
      .setToken("sourceFingerprint", std.crypto.Sha256.digest(std.bytes.Bytes.ofString("source-a")).toHex());
    final cassetteB = ComponentValues().setToken("stations", '[{"connector":"b","x":0,"y":0}]')
      .setToken("sourceFingerprint", std.crypto.Sha256.digest(std.bytes.Bytes.ofString("source-b")).toHex());
    final cassetteChanged = ComponentValues().setToken("stations", '[{"connector":"b","x":0,"y":1}]')
      .setToken("sourceFingerprint", std.crypto.Sha256.digest(std.bytes.Bytes.ofString("source-b")).toHex());
    if (cassetteType.key(cassetteA) == cassetteType.key(cassetteB)
      || cassetteType.bomKey(cassetteA) != cassetteType.bomKey(cassetteB)
      || cassetteType.bomKey(cassetteA) == cassetteType.bomKey(cassetteChanged)) {
      throw "Cassette purchase identity must ignore source IDs but preserve station geometry";
    }
    final motorPlate = materia.machine.assembly.MotorPlate.recipeType().create().bom.partNumber;
    final carriage = materia.machine.structural.LinearAxis.Carriage.recipeType().create().bom.partNumber;
    if (motorPlate != "MOTOR-PLATE-17HS19-1684S1-T6"
      || !std.regex.Regex.compile("^CARRIAGE-LEAD-SCREW-[A-F0-9]{8}$").unwrap().isMatch(carriage)
      || PartNumberLint.problems(motorPlate).length != 0 || PartNumberLint.problems(carriage).length != 0) {
      throw 'Axis mount identities: $motorPlate, $carriage';
    }
    final twinRail = materia.machine.assembly.ScrewAxisPart.recipeType();
    final sfuAxis = materia.machine.assembly.Sfu20AxisPart.recipeType();
    final axisParts = [
      twinRail.create().bom.partNumber,
      twinRail.create(ComponentValues().setToken("kind", "carriage")).bom.partNumber,
      sfuAxis.create().bom.partNumber,
      sfuAxis.create(ComponentValues().setToken("kind", "riserLeft")).bom.partNumber
    ];
    for (number in axisParts) {
      if (!std.regex.Regex.compile("^(TWIN-RAIL-SCREW|SFU20-AXIS)-[A-Z]+-[A-F0-9]{8}$").unwrap().isMatch(number)
        || PartNumberLint.problems(number).length != 0) {
        throw 'Axis part identity: $number';
      }
    }
    final routerParts = [
      materia.machine.milling.routing.ToolFork.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.ToolRack.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.DustShoe.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.Spoilboard.recipeType().create().bom.partNumber,
      materia.machine.milling.routing.VacuumTable.recipeType().create().bom.partNumber
    ];
    final routerExpected = [
      "ROUTER-TOOL-FORK",
      "ROUTER-TOOL-RACK",
      "ROUTER-DUST-SHOE",
      "ROUTER-SPOILBOARD",
      "ROUTER-VACUUM-TABLE"
    ];
    for (i in 0...routerParts.length) {
      if (routerParts[i] != routerExpected[i]
        || PartNumberLint.problems(routerParts[i]).length != 0) {
        throw 'Router part identity: ${routerParts[i]}';
      }
    }
    final mandrel = materia.machine.hobbing.ExpandingMandrel.recipeType().create().bom.partNumber;
    final rotaryClamp = materia.machine.hobbing.RotaryClamp.recipeType().create().bom.partNumber;
    if (mandrel != "MANDREL-ASSUMED-D59-E0.05" || rotaryClamp != "CLAMP-ASSUMED-100NM-120x150"
      || PartNumberLint.problems(mandrel).length != 0 || PartNumberLint.problems(rotaryClamp).length != 0) {
      throw 'Mandrel or rotary clamp identity: $mandrel, $rotaryClamp';
    }
    final spindlePart = materia.machine.hobbing.HobSpindlePart.recipeType().create().bom.partNumber;
    final floatingBearing = materia.machine.hobbing.FloatingRadialBearing.recipeType().create().bom.partNumber;
    if (spindlePart != "BT30-D80-INCLUDED-ROTOR" || floatingBearing != "FLOAT-BRG-ASSUMED-15x32x9"
      || PartNumberLint.problems(spindlePart).length != 0 || PartNumberLint.problems(floatingBearing).length != 0) {
      throw "Hobber design and bearing identities must reflect their specified roles";
    }
    if (hasHobberCad) {
      final saddleZ = hobber.HobberZSaddle.saddleType().create().bom.partNumber;
      final saddleX = hobber.HobberXCarriage.carriageType().create().bom.partNumber;
      if (saddleZ != "HOBBER-GE-Z-SADDLE" || saddleX != "HOBBER-GE-X-CARRIAGE"
        || PartNumberLint.problems(saddleZ).length != 0 || PartNumberLint.problems(saddleX).length != 0) {
        throw "Hobber design and bearing identities must reflect their specified roles";
      }
    }
    final hobberParts = [
      materia.machine.hobbing.MandrelSleeve.recipeType().create().bom.partNumber,
      materia.machine.hobbing.TableHousing.recipeType().create().bom.partNumber,
      materia.machine.hobbing.SpindleHousing.recipeType().create().bom.partNumber,
      materia.machine.hobbing.TablePlaten.recipeType().create().bom.partNumber,
      materia.machine.hobbing.FlexsplineCupBlank.recipeType().create().bom.partNumber,
      materia.machine.hobbing.HobberBracket.recipeType().create().bom.partNumber,
      materia.machine.hobbing.OutboardSupport.recipeType().create().bom.partNumber,
      materia.machine.hobbing.SwivelHousing.recipeType().create().bom.partNumber,
      materia.machine.hobbing.HobArbor.recipeType().create().bom.partNumber
    ];
    final hobberExpected = [
      "MANDREL-SLEEVE",
      "HOBBER-TABLE-HOUSING",
      "ROBOTDIGG-2049-BT30-D80-6000",
      "HOBBER-TABLE-PLATEN",
      "FLEXSPLINE-CUP-BLANK",
      "HOBBER-BRACKET",
      "HOB-OUTBOARD-HOUSING-D40-DB7002",
      "SWIVEL-HOUSING",
      "HOB-ARBOR-BT30"
    ];
    for (i in 0...hobberParts.length) {
      if (hobberParts[i] != hobberExpected[i]
        || PartNumberLint.problems(hobberParts[i]).length != 0) {
        throw 'Hobber part identity: ${hobberParts[i]}';
      }
    }
    final toolService = materia.machine.robotics.ToolServiceModule.recipeType().create().bom.partNumber;
    if (!std.regex.Regex.compile("^TOOL-SERVICE-SOCKET-[A-F0-9]{8}$").unwrap().isMatch(toolService)
      || PartNumberLint.problems(toolService).length != 0) {
      throw 'Tool service identity: $toolService';
    }
    final hob = Hob.recipeType().create().bom.partNumber;
    if (hob != "HOB-ASSUMED-M0.3-D32-B16-1S-12G" || PartNumberLint.problems(hob).length != 0)
      throw 'Hob identity: $hob';
    final driverA = materia.machine.motion.MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1), 1);
    final driverB = materia.machine.motion.MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1.5),
      16);
    if (driverA.bom.partNumber != "DRIVER-ASSUMED-TMC2209" || driverA.bom.partNumber != driverB.bom.partNumber
      || driverA.bom.valuesKey != driverB.bom.valuesKey) {
      throw "Driver settings must not change the purchase identity";
    }
    final cabinetA = materia.machine.control.ControlCabinet(ComponentValues().setInteger("inputs", 8));
    final cabinetB = materia.machine.control.ControlCabinet(ComponentValues().setInteger("inputs", 16));
    if (cabinetA.bom.partNumber != "CABINET-ASSUMED-800x300x1000-4R"
      || cabinetA.bom.partNumber != cabinetB.bom.partNumber || cabinetA.bom.valuesKey != cabinetB.bom.valuesKey) {
      throw "Derived I/O must not change the cabinet purchase identity";
    }
    final purchases = materia.machine.component.Bom();
    purchases.addComponent(driverA);
    purchases.addComponent(driverB);
    purchases.addComponent(cabinetA);
    purchases.addComponent(cabinetB);
    if (purchases.lines().length != 2 || purchases.lines()[0].quantity != 2 || purchases.lines()[1].quantity != 2)
      throw "Equivalent purchases must roll up despite different settings";
  }
}
