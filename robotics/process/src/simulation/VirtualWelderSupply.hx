package materia.process.simulation;

import materia.process.WelderProcessDevice.WelderChannels;
import materia.process.tool.WeldSensor.WeldReading;
import materia.process.tool.WeldSensor;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.Simulation;
import std.Int64;

/** ProcessKit owns the board welding profile and maps its numeric samples to the authored sensor. */
class VirtualWelderSupply implements SimulationWelderSupply {
  var sequence:Int64 = Int64.ofInt(0);
  var publicationSequence:Int64 = Int64.ofInt(0);
  var latest:WeldReading = WeldSensor.idle();

  public function new(final simulation:Simulation, final runtime:RobotRuntime, final robotIndex:Int,
      final sensorId:String, final slot:Int = 0) {}

  public static function configure(options:VirtualDeviceOptions,
      blueprint:RobotRuntimeBlueprint,
      channels:WelderChannels,
      efficiency:Float,
      slot:Int = 0):Void {
    final indices:Array<Float> = [];
    for (name in [channels.arc, channels.wireSpeed, channels.voltage]) {
      var found = -1;
      for (i in 0...blueprint.channels.length) {
        if (blueprint.channels[i].id == name) found = i;
      }
      if (found < 0) throw 'Virtual welder channel "$name" is undeclared';
      indices.push(found);
    }
    options.peripheralKind = 1;
    options.externalSensorSlots = [slot];
    options.peripheralParameters = [slot, indices[0], indices[1], indices[2], 0.02, 0.2, efficiency];
  }

  public function observe(dt:Float, timestamp:Int64, grounded:Bool):WeldReading {
    simulation.setVirtualDeviceInput(robotIndex, 1, 0, grounded ? 1.0 : 0.0);
    final value = simulation.virtualDeviceSensor(robotIndex, slot);
    final sample = value.get_sample();
    if (Int64.compare(sample.get_sequence(), sequence) > 0) {
      final values = [for (i in 0...sample.get_value_count()) value.get_values(i)];
      if (!WeldSensor.valid(values)) throw "Malformed virtual welding sensor";
      publicationSequence = Int64.add(publicationSequence, Int64.ofInt(1));
      // RKD6 joint and peripheral records carry ticks from the same board oscillator.
      // Observe the runtime first so an endpoint reset has advanced its clock epoch.
      runtime.snapshot();
      runtime.publishSensorFrame(sensorId,
        values,
        publicationSequence,
        sample.get_source_timestamp_ns(),
        runtime.endpoint.sourceClockId());
      sequence = sample.get_sequence();
      latest = WeldSensor.reading(values);
    }
    return latest;
  }
  public function safe():Void simulation.stopVirtualDevice(robotIndex);
  public function reset():Void {
    // The simulation recreates the board; preserve publication ordering across that device epoch.
    sequence = Int64.ofInt(0);
    latest = WeldSensor.idle();
  }
}
