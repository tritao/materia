package materia.process.simulation;

import materia.process.WelderDeviceOwner;
import materia.process.WelderChannelBinding;
import materia.process.WelderRuntimeBinding;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.process.tool.WeldSensor;
import materia.process.tool.WeldSensor.WeldReading;
import materia.robot.runtime.RobotRuntime;

/** The CAD mission drives the real TCP adapter; the fake, when used, owns its independent watchdog. */
class ModbusWelderSupply implements SimulationWelderSupply {
  final bridge:WelderRuntimeBinding;

  public function new(public final welder:WelderDeviceOwner,
      runtime:RobotRuntime,
      channels:WelderChannels,
      sensorId:String,
      final clock:() -> Float,
      final pollOwner:(Bool) -> Void) {
    bridge = WelderRuntimeBinding(runtime, WelderChannelBinding(channels, welder, welder, (_:Float) -> {}),
      sensorId, "robotkit.simulation");
  }
  public function observe(dt:Float, timestamp:Int64, grounded:Bool):WeldReading {
    pollOwner(grounded);
    final frame = bridge.update(clock(), timestamp);
    return WeldSensor.reading(frame.values.toArray());
  }
  public function safe():Void {
    bridge.safe();
    welder.safe();
  }
  public function reset():Void safe();
}
