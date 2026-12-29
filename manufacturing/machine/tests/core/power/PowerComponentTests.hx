import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.power.BatteryPack;
import materia.machine.control.power.BatterySimulator;
import materia.machine.control.power.BatteryStorage;
import materia.machine.control.power.Inverter;
import materia.machine.control.power.IsolatedDcConverter;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.robotics.RobotFlange;
import materia.machine.welding.WeldingPowerSource;
import std.Int64;

class PowerComponentTests {
  static var checks:Int = 0;
  static function check(value:Bool, detail:String):Void {
    if (!value) throw detail;
    checks++;
  }
  static function rejects(action:() -> Void, detail:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, detail);
  }
  public static function main():Void {
    final battery = BatteryPack(48, 25000, 1000, 600, 300, 230, 2);
    final storage = BatteryStorage.of(battery);
    check(storage != null && storage.nominalVolts == 48 && storage.capacityWh == 25000,
      "Energy capacity must be discoverable as a CAD facet");
    check(battery.outputRating("power2").voltage.volts() == 48,
      "Every declared terminal supplies the nominal DC voltage");
    rejects(() -> {
      battery.outputRating("missing");
    }, "Unknown outputs must be rejected");
    if (storage == null) throw "Battery storage facet is missing";
    check(storage.fullVoltage > storage.nominalVolts
      && storage.cutoffVoltage > storage.emptyVoltage && storage.internalResistanceOhms > 0,
      "Battery CAD carries a voltage curve, cutoff, and resistance for its runtime model");
    final inverter = Inverter(48, 230, 10000, {length: 600, width: 400, height: 300, massKg: 45});
    check(Math.abs(inverter.inputPower(9200) - 10000) < 1e-9, "Losses increase battery demand");
    rejects(() -> {
      inverter.inputPower(10001);
    }, "A continuous overload is rejected");
    rejects(() -> {
      inverter.inputPower(Math.NaN);
    }, "A nonfinite load is rejected");
    check(inverter.bridges().length == 0 && inverter.conversions().length == 1,
      "Inverter is a conversion boundary, not an electrically transparent bridge");
    final cell = MachineAssembly();
    cell.addComponent("battery", battery);
    cell.addComponent("inverter", inverter);
    cell.addComponent("source", WeldingPowerSource());
    cell.connectPorts("battery-inverter", "battery", "power1", "inverter", "dc");
    cell.connectPorts("inverter-welder", "inverter", "mains", "source", "mains");
    final input = cell.upstream("source", "mains");
    check(!input.external && input.port.instanceId == "battery", "The ultimate energy source is the battery");
    final path = cell.upstreamChain("source", "mains");
    check(path.contains("inverter/mains") && path.contains("inverter/dc"),
      "Energy tracing traverses the inverter conversion");
    rejects(() -> {
      BatteryPack(48, -1, 1000, 600, 300, 230);
    }, "Negative capacity is rejected");
    rejects(() -> {
      BatteryPack(48, 25000, Math.POSITIVE_INFINITY, 600, 300, 230);
    }, "Infinite envelope is rejected");
    rejects(() -> {
      Inverter(48, 230, 10000, {length: 600, width: 400, height: 300, massKg: 45}, 1.1);
    }, "Impossible efficiency is rejected");
    rejects(() -> {
      BatteryStorage(48, 1000, {fullVoltage: 40, emptyVoltage: 35, cutoffVoltage: 38});
    }, "Invalid battery voltage curves are rejected");

    final profile = BatteryStorage(48, 100, {
      fullVoltage: 54.6,
      emptyVoltage: 40,
      cutoffVoltage: 42,
      internalResistanceOhms: 0.02,
      maxDischargeCurrentA: 250,
      maxChargePowerW: 5000,
      chargeEfficiency: 0.95
    });
    final discharging = BatterySimulator("pack", profile, 0.8);
    final loaded = discharging.advance(1000, 0, 36, Int64.ofInt(1_000_000_000));
    final initialVoltage = profile.emptyVoltage + (profile.fullVoltage - profile.emptyVoltage) * 0.8;
    check(loaded.currentAmps > 0
      && loaded.voltageVolts < initialVoltage && loaded.chargeFraction < 0.8 && loaded.remainingEnergyWattHours < 80,
      "Measured load integrates positive pack current, energy loss and resistive voltage sag");
    final low = BatterySimulator("low", profile, 0.02);
    low.advance(100, 0, 1, Int64.ofInt(1_000_000_000));
    check(!low.supplyAvailable, "A low-charge pack below its cutoff cannot supply the welding arc");
    final sagging = BatterySimulator("sagging", profile, 0.3);
    final sagged = sagging.advance(5000, 0, 1, Int64.ofInt(1_000_000_000));
    check(sagged.remainingEnergyWattHours > 20 && sagged.voltageVolts < profile.cutoffVoltage
      && !sagging.supplyAvailable,
      "Voltage sag trips the supply even when the pack still has usable stored energy");
    final recovered = sagging.advance(0, 0, 1, Int64.ofInt(2_000_000_000));
    check(recovered.voltageVolts > profile.cutoffVoltage && sagging.supplyAvailable
      && Math.abs(recovered.remainingEnergyWattHours - sagged.remainingEnergyWattHours) < 1e-9,
      "Removing an unsupported load restores open-circuit voltage without inventing charge");
    final overloaded = BatterySimulator("overload", profile);
    overloaded.advance(40000, 0, 1, Int64.ofInt(1_000_000_000));
    check(!overloaded.supplyAvailable, "A demand outside the pack's current envelope trips the supply");
    final charging = BatterySimulator("charging", profile, 0.2);
    final charged = charging.advance(0, 10, 1800, Int64.ofInt(1_000_000_000));
    check(charged.currentAmps < 0 && charged.chargeFraction > 0.2,
      "A dock charger reports negative current and increases stored energy");
    final motor = MachineAssembly();
    motor.addComponent("base", RobotFlange(50));
    motor.addComponent("motor", NemaStepper.frame(23));
    motor.addComponent("driver", MotorDriver("GENERIC-DM542", materia.machine.control.power.PhaseRmsCurrent(2.8), 16));
    motor.addMateOnAxis("turn", "continuous", "base", "face", "motor", "mountFace", {axis: AssemblyVector(0, 0, 1)});
    motor.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    motor.addMotor("drive", "turn", "motor", "driver");
    motor.addComponent("supply",
      PowerSupply(materia.machine.control.power.DcVoltage(24), materia.machine.control.power.DcCurrent(10)));
    motor.addMate("supply-mount", "fixed", "base", "face", "supply", "mount");
    motor.connectPorts("driver-power", "supply", "power1", "driver", "power");
    final before = motor.actuatorFor("drive").maxRate;
    motor.replaceComponent("supply", IsolatedDcConverter(48, 24, 10, 1));
    motor.addComponent("battery", BatteryPack(48, 1000, 300, 200, 100, 10));
    motor.connectPorts("pack", "battery", "power1", "supply", "dc");
    check(Math.abs(before - motor.actuatorFor("drive").maxRate) < 1e-9,
      "Driver voltage uses the converter output, not the upstream 48 V pack");
    check(motor.upstream("driver", "power").port.instanceId == "battery", "Energy still traces to the pack");
    rejects(() -> {
      motor.replaceComponent("supply", BatteryPack(48, 1000, 300, 200, 100, 10));
    }, "A replacement missing the mounting interface is rejected");
    check(Math.abs(before - motor.actuatorFor("drive").maxRate) < 1e-9,
      "Failed replacement does not mutate the assembly");
    rejects(() -> {
      motor.replaceComponent("missing",
        PowerSupply(materia.machine.control.power.DcVoltage(24), materia.machine.control.power.DcCurrent(10)));
    }, "Replacing an unknown member fails");
    PowerSupplyTests.run();
    println('Power components: $checks checks passed, existing voltage-resolution checks passed');
  }
}
