package robotkit.simulation;

import nativekit.sim.SimSession;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeSensorBlueprint;
import std.Int64;

/**
 * The live upstream pressure of a cell's simulated air and oil supplies. Ordinary cylinder force follows that
 * pressure; explicitly declared pilot checks can retain charged port pressure on supply loss until piloted open,
 * and every pressure input reads its supply through its switch's setpoint and hysteresis after each physics tick.
 * A session reset restores every supply to its rated pressure; resetting one robot does not, since the supply is outside it.
 */
private class FluidSwitchEntry {
  public final runtime:RobotRuntime;
  public final sensor:RobotRuntimeSensorBlueprint;
  public final supply:String;
  public var on:Bool;

  public function new(runtime:RobotRuntime, sensor:RobotRuntimeSensorBlueprint, supply:String, on:Bool) {
    this.runtime = runtime;
    this.sensor = sensor;
    this.supply = supply;
    this.on = on;
  }
}

class SimulatedFluidSupplies implements SimulationStepObserver {
  final simulation:Simulation;
  final rated = new Map<String, Float>();
  final pressures = new Map<String, Float>();
  final drives:Array<{robotIndex:Int, drive:Int, supply:String, ratedPressure:Float}> = [];
  final switches:Array<FluidSwitchEntry> = [];
  var sequence:Int64 = Int64.ofInt(0);

  /** `robots` are the simulation's robots by index; supplies are named by the occurrence ids the drives carry. */
  public function new(simulation:Simulation, session:SimSession,
      robots:Array<{runtime:RobotRuntime, blueprint:RobotRuntimeBlueprint}>) {
    if (simulation == null || session == null || robots == null)
      throw "Simulated fluid supplies need a simulation, its session and its robots";
    this.simulation = simulation;
    for (robotIndex in 0...robots.length) {
      var blueprint = robots[robotIndex].blueprint;
      for (index in 0...blueprint.cylinderDrives.length) {
        var drive = blueprint.cylinderDrives[index];
        if (!(drive.ratedPressure > 0)) continue;
        var known = rated.get(drive.supply);
        if (known != null && Math.abs(known - drive.ratedPressure) > 1e-6)
          throw 'Supply "${drive.supply}" feeds cylinders rated at ${known} and ${drive.ratedPressure} Pa';
        rated.set(drive.supply, drive.ratedPressure);
        drives.push({robotIndex: robotIndex, drive: index, supply: drive.supply, ratedPressure: drive.ratedPressure});
      }
    }
    for (robot in robots) {
      for (sensor in robot.blueprint.externalSensorLayout()) {
        if (sensor.kind == "pressure_input") {
          var supply = sensor.supply;
          if (supply == null || !rated.exists(supply))
            throw 'Pressure input "${sensor.id}" watches a supply that feeds no simulated cylinder';
          switches.push(new FluidSwitchEntry(robot.runtime, sensor, supply, true));
        }
      }
    }
    for (supply => pressure in rated) pressures.set(supply, pressure);
    session.addResetObserver(restoreRated);
  }

  public function supplies():Array<String> return [for (supply in rated.keys()) supply];

  public function pressure(supply:String):Float {
    var value = pressures.get(supply);
    if (value == null) throw 'Unknown fluid supply "$supply"';
    return value;
  }

  /** Sets a supply's gauge pressure, Pa: zero for a lost supply, its rated pressure when restored. */
  public function setPressure(supply:String, pressurePa:Float):Void {
    if (!rated.exists(supply)) throw 'Unknown fluid supply "$supply"';
    if (!Math.isFinite(pressurePa) || pressurePa < 0) throw "Supply pressure must be finite and not negative";
    pressures.set(supply, pressurePa);
    for (drive in drives) {
      if (drive.supply == supply)
        simulation.setCylinderPressureRatio(drive.robotIndex, drive.drive, pressurePa / drive.ratedPressure);
    }
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    if (switches.length == 0) return;
    sequence = Int64.add(sequence, Int64.ofInt(1));
    for (entry in switches) {
      var supplied = pressure(entry.supply);
      entry.on = entry.on ? supplied >= entry.sensor.windowLower - entry.sensor.hysteresis
        : supplied >= entry.sensor.windowLower;
      entry.runtime.publishSensorFrame(entry.sensor.id, [entry.on ? 1.0 : 0.0], sequence, sourceTimestampNs,
        entry.runtime.sourceClockId);
    }
  }

  function restoreRated():Void {
    for (supply => pressure in rated) setPressure(supply, pressure);
    for (entry in switches) entry.on = true;
  }
}
