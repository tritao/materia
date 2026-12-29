import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;

private class ProcurementTestPart extends MachineComponent {
  public function new(final width:Float) {
    super("PROCUREMENT-TEST", "Procurement test part", "steel");
  }
  public function intent(value:Procurement,
      ?terms:Array<materia.machine.component.Procurement.ProcurementRequirement>):Void
    addFacet(ProcurementIntent(value, terms));
  public function assumed():Void addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
    .setToken("ratingsBasis", "Assumed").setToken("errorsBasis", "Stated").setToken("source", "")));
  public function stated():Void addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
    .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  override public function values():ComponentValues return ComponentValues().setNumber("width", width);
}

class ProcurementTests {
  static function requireProcurement(value:Null<Procurement>):Procurement {
    if (value == null) throw "Missing procurement intent";
    return value;
  }
  public static function main():Void run();
  public static function run():Void {
    final type = ComponentType("test.procurement", [ComponentRecipeSupport.length("width", 10)],
      v -> ProcurementTestPart(v.number("width")))
      .numbered(v -> "TEST-" + materia.machine.component.Dimension.format(v.number("width")))
      .procured(_ -> Buy(null, null, "ISO 123"))
      .requiring(v -> [ProcurementCodec.requirement("width", "mm", null, null, v.number("width"))]);
    final values = ComponentValues().setNumber("width", 12.34567);
    final data = ProcurementCodec.document(requireProcurement(type.procurement(values)));
    final requirements = type.requirements(values);
    if (data.kind != "Buy" || data.standard != "ISO 123" || requirements.length != 1
      || requirements[0].name != "width" || requirements[0].unit != "mm"
      || requirements[0].nominal != materia.machine.component.Dimension.format(12.34567)) {
      throw "Recipe procurement and structured requirements must use resolved values";
    }
    final selectedInputs = ComponentType("test.requirement-inputs", [
      ComponentRecipeSupport.length("width", 10), ComponentRecipeSupport.quantity("force", 50, "N"),
      ComponentRecipeSupport.quantity("delay", 0.05, "s"),
      ComponentRecipeSupport.choice("hand", ["left", "right"], "right")
    ], v -> ProcurementTestPart(v.number("width")))
      .requiringInputs(["width", "hand"], ["force"], ["delay"]);
    final selectedTerms = selectedInputs.requirements(ComponentValues());
    if (selectedTerms.length != 4 || selectedTerms[0].nominal != "10" || selectedTerms[1].nominal != "right"
      || selectedTerms[2].min != "50" || selectedTerms[3].max != "0.05") {
      throw "Declared input requirements must retain values, units and bounds";
    }
    final part = ProcurementTestPart(10);
    part.intent(Make("machining"));
    final facet = ProcurementIntent.of(part);
    if (facet == null || ProcurementCodec.document(facet.value).kind != "Make")
      throw "A non-recipe part must retain its declared procurement intent";
    final assumed = ProcurementTestPart(10);
    assumed.intent(Buy(null, null, null), [ProcurementCodec.requirement("width", "mm", null, null, 10)]);
    assumed.assumed();
    if (assumed.bom.maturity != "Assumed"
      || ProcurementCodec.document(requireProcurement(assumed.bom.procurement)).kind != "Buy") {
      throw "Maturity must remain separate from procurement intent";
    }
    if (materia.machine.control.ControlCabinet.recipeType().create().bom.maturity != "Assumed")
      throw "Assumed catalogue components must retain assumed maturity";
    final assembly = materia.machine.assembly.MachineAssembly();
    assembly.addComponent("part", assumed);
    final excluded = ProcurementTestPart(12);
    excluded.intent(NotSupplied);
    excluded.stated();
    assembly.addComponent("excluded", excluded);
    final document = assembly.bomDocument("test", "abc", "2026-01-01T00:00:00Z");
    final exported = document.procurement[0].item.procurement;
    if (exported == null || exported.kind != "Buy" || document.procurement[0].item.maturity != "Assumed"
      || document.procurement[0].item.requirements.length != 1 || document.procurement[0].item.material != null
      || document.procurement.length != 1 || document.assembly.lines.length != 2) {
      throw "BOM export must retain procurement, maturity and structured requirements";
    }
    final saved = materia.machine.assembly.MachineAssembly();
    saved.addComponent("cabinet", materia.machine.control.ControlCabinet.recipeType().create());
    saved.addBomItem(assumed.bom);
    final restored = materia.machine.assembly.MachineAssembly.decode(saved.encode(),
      materia.machine.control.ControlComponents.registry());
    final restoredLines =
      [for (item in restored.billOfMaterials().lines()) if (item.partNumber == assumed.bom.partNumber) item];
    if (restoredLines.length != 1 || restoredLines[0].procurement == null
      || ProcurementCodec.document(restoredLines[0].procurement).kind != "Buy"
      || restoredLines[0].maturity != "Assumed" || restoredLines[0].requirements == null
      || restoredLines[0].requirements.length != 1 || restoredLines[0].requirements[0].nominal != "10") {
      throw "Assembly serialization must preserve explicit procurement requirements";
    }
    var assumedRecipes = 0;
    final catalogRegistry = materia.machine.component.MachineKitComponents.standard();
    materia.machine.control.ControlComponents.register(catalogRegistry);
    materia.machine.enclosure.cover.CoverComponents.register(catalogRegistry);
    materia.machine.enclosure.EnclosureComponents.register(catalogRegistry);
    materia.machine.extrusion.ExtrusionComponents.register(catalogRegistry);
    materia.machine.foam.FoamComponents.register(catalogRegistry);
    materia.machine.hmi.HmiComponents.register(catalogRegistry);
    materia.machine.hobbing.HobbingComponents.register(catalogRegistry);
    materia.machine.fluid.hydraulic.HydraulicComponents.register(catalogRegistry);
    materia.machine.milling.MillingComponents.register(catalogRegistry);
    materia.machine.hmi.pendant.PendantComponents.register(catalogRegistry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(catalogRegistry);
    materia.machine.pressbrake.PressBrakeComponents.register(catalogRegistry);
    materia.machine.printing.PrintingComponents.register(catalogRegistry);
    materia.machine.robotics.RoboticsComponents.register(catalogRegistry);
    materia.machine.milling.routing.RoutingComponents.register(catalogRegistry);
    materia.machine.structural.StructuralComponents.register(catalogRegistry);
    materia.machine.tooling.ToolingComponents.register(catalogRegistry);
    materia.machine.control.vision.VisionComponents.register(catalogRegistry);
    for (recipe in catalogRegistry.all()) {
      var candidate:MachineComponent;
      try candidate = recipe.create() catch (_:Exception) continue;
      if (!(candidate is AssumedCatalogComponent)) continue;
      assumedRecipes++;
      final item = candidate.bom;
      final requirementTerms = item.requirements;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || requirementTerms == null || requirementTerms.length == 0) {
        throw 'Assumed recipe ${recipe.id} must declare Buy and structured requirements';
      }
    }
    if (assumedRecipes < 20) throw "The assumed-recipe test did not cover the registered catalog";
    final casting = materia.machine.milling.MillCasting.recipeType().create().bom;
    if (casting.procurement == null || ProcurementCodec.document(casting.procurement).kind != "Make"
      || casting.maturity != "Stated") {
      throw "The mill casting must declare its process and stated maturity";
    }
    final driver = materia.machine.motion.MotorDriver.recipeType().create().bom;
    final driverTerms = driver.requirements;
    if (driver.procurement == null || ProcurementCodec.document(driver.procurement).kind != "Buy"
      || driver.maturity != "Assumed" || driverTerms == null
      || [for (term in driverTerms) if (term.name == "maximumCurrent" && term.unit == "A rms" && term.min != null) term]
      .length != 1) {
      throw "An assumed driver must declare its selection ratings";
    }
    final rectifier = materia.machine.control.power.ThreePhaseRectifier.recipeType().create().bom;
    final rectifierTerms = rectifier.requirements;
    if (rectifier.procurement == null || ProcurementCodec.document(rectifier.procurement).kind != "Buy"
      || rectifier.maturity != "Stated" || rectifierTerms == null
      || [for (term in rectifierTerms) if (term.name == "lineVoltage" && term.unit == "V" && term.nominal != null) term]
      .length != 1) {
      throw "A rectifier must keep stated ratings and electrical units";
    }
    final servo = materia.machine.motion.ServoMotor.model("GENERIC-SERVO-200W");
    final servoKind = ProcurementCodec.document(requireProcurement(servo.bom.procurement));
    final servoTerms = servo.bom.requirements;
    if (servoKind.kind != "Buy" || servo.bom.maturity != "Assumed" || servoTerms == null
      || [for (term in servoTerms) if (term.name == "peakTorque" && term.min != null && term.unit == "N m") term].length
      != 1
      || [for (term in servoTerms) if (term.name == "encoderResolution" && term.unit == "count/rev") term].length != 1)
      {
      throw "An assumed servo must be a Buy with structured rating requirements";
    }
    final selected = materia.machine.motion.LeadshineServo.catalog().designations()[0];
    final catalogServo = materia.machine.motion.ServoMotor.model(selected);
    final catalogKind = ProcurementCodec.document(requireProcurement(catalogServo.bom.procurement));
    if (catalogKind.kind != "Buy" || catalogKind.manufacturer != "Leadshine" || catalogKind.mpn != selected
      || catalogServo.bom.maturity != "Catalog") {
      throw "A sourced catalogue servo must retain its selection and maturity";
    }
    for (candidate in [
      materia.machine.motion.ShaftBrakePart.recipeType().create(),
      materia.machine.motion.ShaftEncoder.recipeType().create(),
      materia.machine.milling.SpindleMotor.recipeType().create(),
      materia.machine.milling.SpindleCartridge.recipeType().create(),
      materia.machine.milling.SpindleCartridge.Er20Holder.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || item.maturity != "Assumed" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'Missing assumed selection requirements for ${item.partNumber}';
      }
    }
    final holder = materia.machine.milling.SpindleCartridge.Er20Holder.recipeType().create().bom;
    if (ProcurementCodec.document(requireProcurement(holder.procurement)).kind != "NotSupplied")
      throw "The ER20 holder is user tooling";
    for (candidate in [
      materia.machine.motion.BallScrew.ballRecipeType().create(),
      materia.machine.motion.BallNut.ballRecipeType().create(),
      materia.machine.motion.LeadScrew.recipeType().create(),
      materia.machine.motion.LeadScrewNut.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'Screw drive components require their assumed selection inputs: ${item.partNumber}';
      }
    }
    final rail = materia.machine.motion.LinearRail.recipeType().create().bom;
    if (rail.procurement == null || ProcurementCodec.document(rail.procurement).kind != "Buy"
      || rail.maturity != "Catalog") {
      throw "A catalog rail must retain its rating source";
    }
    final fastener = materia.machine.standard.SocketHeadCapScrew.recipeType().create().bom;
    if (fastener.procurement == null || ProcurementCodec.document(fastener.procurement).standard != "ISO 4762"
      || fastener.maturity != "Catalog") {
      throw "A standard fastener must carry its declared standard";
    }
    final flangeBolt = materia.machine.standard.HexFlangeBolt.metric("M6", 10).bom;
    if (flangeBolt.procurement == null || ProcurementCodec.document(flangeBolt.procurement).standard != "ISO 4162"
      || flangeBolt.maturity != "Catalog") {
      throw "A flange bolt must retain its standard and catalogue maturity";
    }
    for (recipe in [
      materia.machine.standard.FlatWasher.recipeType(),
      materia.machine.standard.HexNut.recipeType(),
      materia.machine.standard.ParallelKey.recipeType(),
      materia.machine.standard.RetainingRing.recipeType(),
      materia.machine.standard.SocketSetScrew.recipeType()
    ]) {
      final item = recipe.create().bom;
      if (item.procurement == null || item.maturity != "Catalog")
        throw 'A standard part must retain its catalogue maturity: ${recipe.id}';
    }
    final gearbox = materia.machine.motion.Gearbox(50, 0.9, 60, 40, 8, true).bom;
    if (gearbox.procurement == null || ProcurementCodec.document(gearbox.procurement).kind != "Buy"
      || gearbox.maturity != "Assumed" || gearbox.requirements == null || gearbox.requirements.length < 5) {
      throw "An assumed gearbox must carry selection requirements";
    }
    final stepper = materia.machine.motion.NemaStepper.model("17HS19-1684S1").bom;
    if (stepper.procurement == null || ProcurementCodec.document(stepper.procurement).mpn != "17HS19-1684S1"
      || stepper.maturity != "Catalog") {
      throw "A named stepper must retain its catalogue evidence";
    }
    final assumedStepper = materia.machine.motion.NemaStepper.model("17HS08-1004S").bom;
    if (assumedStepper.maturity != "Assumed" || assumedStepper.requirements == null
      || [for (term in assumedStepper.requirements) if (term.name == "holdingTorque" && term.min == "0.13") term].length
      != 1) {
      throw "The pancake stepper's assumed ratings must remain requirements";
    }
    final openBuildsStepper = materia.machine.motion.NemaStepper.model("OPENBUILDS-NEMA23-56").bom;
    if (openBuildsStepper.procurement == null
      || ProcurementCodec.document(openBuildsStepper.procurement).manufacturer != null
      || openBuildsStepper.maturity != "Assumed") {
      throw "A geometry reference is not a manufacturer part selection";
    }
    final genericStepper = materia.machine.motion.NemaStepper.frame(17, 50).bom;
    if (genericStepper.procurement == null || genericStepper.maturity != "Assumed"
      || genericStepper.requirements == null || genericStepper.requirements.length != 2) {
      throw "A generic stepper must retain its selection requirements";
    }
    for (candidate in [
      materia.machine.motion.LimitSwitch.recipeType().create(),
      materia.machine.motion.ProximitySwitch.recipeType().create(),
      materia.machine.control.DigitalSensor.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'An assumed sensor must declare its selection requirements: ${item.partNumber}';
      }
    }
    final robotFlange = materia.machine.robotics.RobotFlange.recipeType().create().bom;
    if (robotFlange.procurement == null || ProcurementCodec.document(robotFlange.procurement).kind != "Make"
      || robotFlange.maturity != "Assumed" || robotFlange.requirements == null || robotFlange.requirements.length < 5) {
      throw "A modeled robot flange must retain its assumed interface dimensions";
    }
    for (candidate in [
      materia.machine.robotics.Pedestal.recipeType().create(),
      materia.machine.robotics.EndEffectorPlate.recipeType().create(),
      materia.machine.robotics.ArmWristFork.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Make"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'A modeled robot structural part must retain its dimensions: ${item.partNumber}';
      }
    }
    final cobotJoint = materia.machine.robotics.CobotJoint.moduleRecipeType().create().bom;
    if (cobotJoint.procurement == null || ProcurementCodec.document(cobotJoint.procurement).kind != "Buy"
      || cobotJoint.maturity != "Assumed" || cobotJoint.requirements == null
      || [for (term in cobotJoint.requirements) if (term.name == "ratedOutputTorque" && term.min == "56") term].length
      != 1) {
      throw "A cobot joint must carry its assumed output rating";
    }
    final wristRotor = materia.machine.robotics.CobotWristRotor("TEST-WRIST-ROTOR",
      materia.machine.robotics.CobotJoint(2)).bom;
    if (wristRotor.procurement == null || ProcurementCodec.document(wristRotor.procurement).kind != "Make"
      || wristRotor.maturity != "Assumed" || wristRotor.requirements == null || wristRotor.requirements.length != 2) {
      throw "An assumed wrist rotor must declare its manufacturing requirements";
    }
    final battery = materia.machine.control.power.BatteryPack(24, 240, 200, 120, 80, 3).bom;
    if (battery.procurement == null || battery.maturity != "Assumed" || battery.requirements == null
      || [for (term in battery.requirements) if (term.name == "continuousCurrent" && term.min == "10") term].length
      != 1) {
      throw "A battery must carry its assumed continuous current";
    }
    final converter = materia.machine.control.power.IsolatedDcConverter(48, 24, 10, 2).bom;
    final charger = materia.machine.control.power.BatteryCharger(48, 3000, 300).bom;
    final inverter = materia.machine.control.power.Inverter(48, 230, 3000, {
      length: 300,
      width: 200,
      height: 100,
      massKg: 5
    }).bom;
    for (item in [converter, charger, inverter]) {
      if (item.procurement == null
        || ProcurementCodec.document(item.procurement).kind != "Buy" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'Power equipment needs explicit selection requirements: ${item.partNumber}';
      }
    }
    for (candidate in [
      materia.machine.motion.DriveWheel.recipeType().create(),
      materia.machine.motion.CasterWheel.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length < 5) {
        throw 'A wheel must carry its dimensional selection requirements: ${item.partNumber}';
      }
    }
    if (ProcurementCodec.document(requireProcurement(materia.machine.printing.PrintedPart().bom.procurement)).kind
      != "NotSupplied") {
      throw "The printed workpiece must not be procured with the printer";
    }
    for (candidate in [
      materia.machine.printing.Hotend.recipeType().create(),
      materia.machine.printing.Nozzle.recipeType().create(),
      materia.machine.printing.HeaterCartridge.recipeType().create(),
      materia.machine.printing.Thermistor.recipeType().create(),
      materia.machine.printing.Fan.recipeType().create(),
      materia.machine.printing.Extruder.recipeType().create(),
      materia.machine.printing.HeatedBed.recipeType().create(),
      materia.machine.control.ThermistorInput.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'A reference printer part must declare selection requirements: ${item.partNumber}';
      }
    }
    final spurGear = materia.machine.motion.transmission.SpurGear.recipeType().create().bom;
    if (spurGear.procurement == null || ProcurementCodec.document(spurGear.procurement).kind != "Make")
      throw "A generated spur gear must declare its manufacturing process";
    for (candidate in [
      materia.machine.structural.LinearMountSteel.recipeType().create(),
      materia.machine.structural.MountDrilledPlate.recipeType().create(),
      materia.machine.structural.LinearAxis.Carriage.recipeType().create(),
      materia.machine.motion.FlangeBearingHousing.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Make")
        throw 'A machined mount must declare its process: ${item.partNumber}';
    }
    for (candidate in [
      materia.machine.motion.LinearScale.recipeType().create(),
      materia.machine.motion.SfuDrawingScrew.drawingRecipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'A reference motion component must declare its requirements: ${item.partNumber}';
      }
    }
    final scaleTerms = materia.machine.motion.LinearScale.recipeType().create().bom.requirements;
    if (scaleTerms == null
      || [for (term in scaleTerms) if (term.name == "resolution" && term.unit == "count/mm") term].length != 1) {
      throw "Linear scale resolution must be expressed per millimetre";
    }
    for (candidate in [
      materia.machine.motion.TorqueMotor.recipeType().create(),
      materia.machine.motion.AngularContactBearing.recipeType().create(),
      materia.machine.motion.CrossedRollerBearing.recipeType().create(),
      materia.machine.motion.RotaryEncoderRing.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || item.maturity != "Assumed" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'Precision reference part needs selection requirements: ${item.partNumber}';
      }
    }
    final ringTerms = materia.machine.motion.RotaryEncoderRing.recipeType().create().bom.requirements;
    if (ringTerms == null || [for (term in ringTerms) if (term.name == "angularAccuracy" && term.unit == "arcsec"
      && term.max == "2") term].length != 1) {
      throw "Ring encoder accuracy must retain arcsecond precision";
    }
    final rotary = materia.machine.motion.PurchasedRotaryPart.recipeType().create().bom;
    if (rotary.procurement == null || ProcurementCodec.document(rotary.procurement).kind != "Buy"
      || rotary.maturity != "Catalog") {
      throw "The purchased rotary table must retain its rated source basis";
    }
    final floatingBearing = materia.machine.hobbing.FloatingRadialBearing.recipeType().create().bom;
    if (floatingBearing.procurement == null || ProcurementCodec.document(floatingBearing.procurement).kind != "Buy"
      || floatingBearing.maturity != "Assumed" || floatingBearing.requirements == null
      || floatingBearing.requirements.length == 0) {
      throw "A floating bearing must declare its assumed selection data";
    }
    final hobRotor = materia.machine.hobbing.HobSpindlePart.recipeType().create();
    final rotorPurchase = materia.machine.component.IncludedInPurchase.of(hobRotor);
    final cartridge = materia.machine.hobbing.SpindleHousing.recipeType().create().bom;
    final hobRotorProcurement = hobRotor.bom.procurement;
    if (rotorPurchase == null || rotorPurchase.ownerPartNumber != cartridge.partNumber
      || hobRotorProcurement == null || ProcurementCodec.document(hobRotorProcurement).kind != "NotSupplied") {
      throw "The BT30 rotor must be included in its complete cartridge purchase";
    }
    final cartridgeProcurement = cartridge.procurement;
    if (cartridgeProcurement == null || ProcurementCodec.document(cartridgeProcurement).kind != "Buy"
      || ProcurementCodec.document(cartridgeProcurement).manufacturer != "RobotDigg") {
      throw "The D80 BT30 cartridge is bought from the catalogue reference";
    }
    final hobArbor = materia.machine.hobbing.HobArbor.recipeType().create();
    final hobArborProcurement = hobArbor.bom.procurement;
    if (hobArborProcurement == null || ProcurementCodec.document(hobArborProcurement).kind != "Make"
      || materia.machine.component.ManufacturingRoute.of(hobArbor) == null) {
      throw "The BT30 hob arbor must retain its separate manufacturing route";
    }
    for (candidate in [
      materia.machine.hobbing.MandrelSleeve.recipeType().create(),
      materia.machine.hobbing.FlexsplineCupBlank.recipeType().create(),
      materia.machine.hobbing.Hob.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "NotSupplied"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'Hobber tooling and workpieces must remain in the engineering BOM: ${item.partNumber}';
      }
    }
    final tube = materia.machine.structural.RectTubeMember.recipeType().create().bom;
    if (tube.procurement == null || ProcurementCodec.document(tube.procurement).kind != "Buy"
      || tube.maturity != "Stated") {
      throw "An unmodified tube member is purchased stock";
    }
    final profile = materia.machine.structural.ProfileMember.tslotRecipeType().create().bom;
    if (profile.procurement == null || ProcurementCodec.document(profile.procurement).kind != "Buy")
      throw "A structural profile member must declare purchased stock";
    final customProfile = materia.machine.structural.ProfileMember(materia.machine.structural.RectTube(30, 30, 2),
      100).bom;
    if (customProfile.procurement == null || ProcurementCodec.document(customProfile.procurement).kind != "Buy")
      throw "A non-recipe profile member must declare purchased stock";
    for (variant in ["cnc-aluminium", "sls-pa12"]) {
      final finger = materia.machine.robotics.OffsetGripperFinger.family().create(variant).bom;
      if (finger.procurement == null
        || ProcurementCodec.document(finger.procurement).process != finger.manufacturingProcess) {
        throw 'Manufacturing intent must use the selected variant process: $variant';
      }
    }
    final insert = materia.machine.structural.CastInsert.recipeType().create(ComponentValues().setToken("role",
      "generic-mount")).bom;
    if (insert.procurement == null || ProcurementCodec.document(insert.procurement).kind != "Make")
      throw "A fabricated casting insert must declare its manufacturing process";
    final socket = materia.machine.structural.FixingSockets.pfeiferStudy({
      outsideDiameter: 8,
      reliefDiameter: 6.2,
      tailWidth: 11,
      tailThickness: 2.2,
      tailWave: 1.4,
      tailBlend: 0.5
    }, 0.5).bom;
    final socketProcurement = socket.procurement;
    if (socketProcurement == null || ProcurementCodec.document(socketProcurement).kind != "Buy"
      || ProcurementCodec.document(socketProcurement).manufacturer != "PFEIFER"
      || ProcurementCodec.document(socketProcurement).mpn != materia.machine.structural.FixingSockets.PFEIFER_REFERENCE
      || socket.maturity != "Assumed" || socket.requirements == null || socket.requirements.length == 0) {
      throw "A catalogue insert must retain its manufacturer and reference";
    }
    for (candidate in [
      materia.machine.fluid.pneumatic.PneumaticCylinder.recipeType().create(),
      materia.machine.fluid.FluidCylinderRod.recipeType().create(),
      materia.machine.fluid.pneumatic.AirSupply.recipeType().create(),
      materia.machine.fluid.pneumatic.SolenoidValve.recipeType().create(),
      materia.machine.fluid.FluidManifold.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || ProcurementCodec.document(item.procurement).kind != "Buy"
        || item.maturity != "Assumed" || item.requirements == null || item.requirements.length == 0) {
        throw 'A reference pneumatic component must declare selection requirements: ${item.partNumber}';
      }
    }
    final hoseRoute = [materia.cad.modeling.Vector(0, 0, 0), materia.cad.modeling.Vector(0, 0, 100)];
    final stockHose = materia.machine.fluid.pneumatic.RoutedHose.stock("10.07.09.00001", hoseRoute).bom;
    if (stockHose.procurement == null || ProcurementCodec.document(stockHose.procurement).manufacturer != "Schmalz"
      || stockHose.maturity != "Catalog") {
      throw "A stock hose must retain its catalogue identity";
    }
    final customHose = materia.machine.fluid.pneumatic.RoutedHose("TEST-HOSE", hoseRoute, 4, 2, 0.011).bom;
    if (customHose.procurement == null || customHose.maturity != "Assumed" || customHose.requirements == null
      || customHose.requirements.length != 4) {
      throw "A custom hose must retain its tube requirements";
    }
    final fitting = materia.machine.fluid.pneumatic.PushInFitting.recipeType().create().bom;
    final cup = materia.machine.fluid.pneumatic.SuctionCup.model("10.01.01.11401").bom;
    final generator = materia.machine.fluid.pneumatic.VacuumGenerator.model("10.02.01.00563").bom;
    for (item in [fitting, cup, generator]) {
      if (item.procurement == null || item.maturity != "Catalog"
        || ProcurementCodec.document(item.procurement).manufacturer != "Schmalz") {
        throw "Catalog vacuum components must retain manufacturer evidence";
      }
    }
    for (candidate in [
      materia.machine.fluid.pneumatic.SuctionCup.recipeType().create(),
      materia.machine.fluid.pneumatic.VacuumGenerator.recipeType().create(),
      materia.machine.fluid.pneumatic.VacuumPressureSensor.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || item.maturity != "Assumed" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'A custom vacuum component needs structured port requirements: ${item.partNumber}';
      }
    }
    final weldingParts:Array<MachineComponent> = [
      materia.machine.welding.WeldingPowerSource(),
      materia.machine.welding.WireFeeder(),
      materia.machine.welding.GasCylinder(),
      materia.machine.welding.WeldingTorch(),
      materia.machine.welding.WeldingTorchNeck(),
      materia.machine.welding.WeldingTorchNozzle(),
      materia.machine.welding.WorkClamp()
    ];
    for (candidate in weldingParts) {
      final item = candidate.bom;
      if (item.procurement == null || item.maturity != "Assumed" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'A welding component must declare selection requirements: ${item.partNumber}';
      }
    }
    if (ProcurementCodec.document(requireProcurement(materia.machine.welding.WorkClamp().bom.procurement)).kind
      != "NotSupplied") {
      throw "The work clamp must be excluded from procurement";
    }
    for (candidate in [
      materia.machine.fluid.hydraulic.HydraulicCylinder.recipeType().create(),
      materia.machine.fluid.FluidCylinderRod.recipeType().create(ComponentValues().setToken("kind", "Hydraulic")),
      materia.machine.fluid.hydraulic.HydraulicSupply.recipeType().create(),
      materia.machine.fluid.hydraulic.HydraulicValve.recipeType().create(),
      materia.machine.fluid.FluidManifold.recipeType().create(ComponentValues().setToken("kind", "Hydraulic")),
      materia.machine.pressbrake.GaugeFinger.recipeType().create()
    ]) {
      final item = candidate.bom;
      if (item.procurement == null || item.maturity != "Assumed" || item.requirements == null
        || item.requirements.length == 0) {
        throw 'A reference press-brake part must declare its requirements: ${item.partNumber}';
      }
    }
    for (candidate in [
      materia.machine.pressbrake.ToolSegment.recipeType().create(),
      materia.machine.pressbrake.ToolClamp.recipeType().create()
    ]) {
      final candidateProcurement = candidate.bom.procurement;
      if (candidateProcurement == null
        || ProcurementCodec.document(candidateProcurement).kind != "NotSupplied") {
        throw "Press-brake tools and clamps must remain in the engineering BOM only";
      }
    }
    final driverBody = materia.machine.screwdriving.ScrewdriverHousing("driver", 120, 25,
      {powered: true, maxTorque: 20, maxSpeed: 62.8}).bom;
    if (driverBody.procurement == null || driverBody.maturity != "Assumed" || driverBody.requirements == null
      || [for (term in driverBody.requirements) if (term.name == "maxTorque" && term.min == "20") term].length != 1) {
      throw "The screwdriver body must carry its required torque";
    }
    final missingRequirement = ProcurementTestPart(11);
    missingRequirement.intent(Buy(null, null, null));
    missingRequirement.assumed();
    final incomplete = materia.machine.assembly.MachineAssembly();
    incomplete.addComponent("incomplete", missingRequirement);
    var missingRejected = false;
    try incomplete.bomDocument("incomplete", "abc", "2026-01-01T00:00:00Z") catch (_:Exception) missingRejected = true;
    if (!missingRejected) throw "An assumed purchase without requirements must fail export";
    final undeclared = materia.machine.assembly.MachineAssembly();
    undeclared.addBomItem({partNumber: "UNDECLARED", description: "Undeclared", quantity: 1, material: null});
    var intentRejected = false;
    try undeclared.bomDocument("undeclared", "abc", "2026-01-01T00:00:00Z") catch (_:Exception) intentRejected = true;
    if (!intentRejected) throw "Missing procurement intent must fail export";
    final noMaturity = materia.machine.assembly.MachineAssembly();
    noMaturity.addBomItem({
      partNumber: "NO-MATURITY",
      description: "No maturity",
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null)
    });
    var maturityRejected = false;
    try noMaturity.bomDocument("no-maturity", "abc",
      "2026-01-01T00:00:00Z") catch (_:Exception) maturityRejected = true;
    if (!maturityRejected) throw "Missing engineering maturity must fail export";
    if (ProcurementCodec.document(NotSupplied).kind != "NotSupplied") throw "Not-supplied intent";
    var rejected = false;
    try ProcurementCodec.document(Make("")) catch (_:Exception) rejected = true;
    if (!rejected) throw "A made part requires a process";
    var precisionRejected = false;
    try ProcurementCodec.requirement("inertia", "kg m2", null, null,
      0.00001) catch (_:Exception) precisionRejected = true;
    if (!precisionRejected) throw "Requirements must not silently round a nonzero value to zero";

  }
}
