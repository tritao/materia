import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.motion.MotorDriver;

/** Driver settings survive recipes and reject settings outside their assumed ratings. */
class MotorDriverTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw message;
  }
  static function rejects(build:() -> MotorDriver, message:String):Void {
    var failed = false;
    try {
      build();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, message);
  }
  public static function run():Void {
    for (name in MotorDriver.catalog().designations()) {
      // The eRob's integrated amplifier and Leadshine EL7 rows come from vendor data; every other row is an assumed generic driver class.
      final metadata = MotorDriver.catalog().metadata(name);
      final vendor = name == materia.machine.motion.ErobActuatorData.INTEGRATED_AMPLIFIER
        || name.startsWith("LEADSHINE-");
      final expected:Conformance = vendor ? NominalEnvelope : GenericApproximation;
      check(metadata.conformance == expected
        && (!name.startsWith("LEADSHINE-") || metadata.source == MotorDriver.LEADSHINE_EL7),
        '$name declares ${expected} catalogue provenance');
      final driver = MotorDriver(name, materia.machine.control.power.PhaseRmsCurrent(1.68), 1);
      final driverType = driver.componentType();
      if (driverType == null) throw 'Missing component type for $name';
      final rebuilt = cast(driverType.create(driver.values()), MotorDriver);
      final loop = rebuilt.rating.currentLoop;
      if (name == "GENERIC-LV-SERVO-AMP" || name == "GENERIC-400V-SERVO-AMP") {
        check(loop != null
          && loop.bandwidthHz == 1000.0 && loop.source.contains("engineering assumption, generic drive"),
          "Only the named LV and 400 V generic amplifiers carry the approved sourced current-loop assumption");
      }
      else {
        check(loop == null, "An unstated drive current loop stays unknown");
      }
      check(rebuilt.current.amps() == driver.current.amps() && rebuilt.microsteps == driver.microsteps
        && rebuilt.statedVoltage == driver.statedVoltage && rebuilt.port("power").required,
        "Driver settings and wired source requirement must survive recipes");
      check(rebuilt.bom.partNumber == driver.bom.partNumber && rebuilt.ports().length == 3,
        "Driver recipe must preserve its BOM and service ports");
    }
    final stepper = MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1.68),
      16,
      materia.machine.control.power.DcVoltage(24));
    check(!stepper.port("power").required && stepper.port("step-dir") != null,
      "An explicit driver voltage permits an unmodelled supply");
    final wired = MotorDriver("GENERIC-DM542", materia.machine.control.power.PhaseRmsCurrent(2.8), 32);
    check(wired.port("power").required && wired.statedVoltage == null,
      "A driver without a stated voltage requires a wired supply");
    final wiredType = wired.componentType();
    if (wiredType == null) throw "Missing component type for wired driver";
    final rebuilt = cast(wiredType.create(wired.values()), MotorDriver);
    check(rebuilt.statedVoltage == null && rebuilt.port("power").required && rebuilt.microsteps == 32,
      "A wired driver remains wired after recipe rebuild");
    check(MotorDriver("GENERIC-SERVO-AMP",
      materia.machine.control.power.PhaseRmsCurrent(5),
      1,
      materia.machine.control.power.DcVoltage(24)).port("bus") != null,
      "A servo amplifier takes bus commands");
    rejects(() -> MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(2.1),
      16,
      materia.machine.control.power.DcVoltage(24)),
      "Reject excessive driver current");
    rejects(() -> MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(0),
      16,
      materia.machine.control.power.DcVoltage(24)),
      "Reject zero driver current");
    rejects(() -> MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1),
      3,
      materia.machine.control.power.DcVoltage(24)),
      "Reject unsupported microsteps");
    rejects(() -> MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(1),
      256,
      materia.machine.control.power.DcVoltage(24)),
      "Reject microsteps above the driver rating");
    rejects(() -> MotorDriver("GENERIC-SERVO-AMP",
      materia.machine.control.power.PhaseRmsCurrent(1),
      16,
      materia.machine.control.power.DcVoltage(24)),
      "Reject microsteps on a servo driver");
    rejects(() -> MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(1),
      16,
      materia.machine.control.power.DcVoltage(48)),
      "Reject excessive supply voltage");
    rejects(() -> MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(1),
      16,
      materia.machine.control.power.DcVoltage(12)),
      "Reject insufficient supply voltage");
  }
}
