package processkit.session;

import materia.project.SceneArtifact.SceneArtifactCellSignal;
import motionkit.event.EventValue;
import robotkit.control.CellSignalBus;
import robotkit.control.CellSignalBus.CellSignalWire;
import std.Int64;

/** The session's cell signal bus: sampled before every tick, reset with the session. */
class CellSignals implements SessionMember {
  public final bus:CellSignalBus;

  public function new(wires:Array<SceneArtifactCellSignal>,
      simulationTime:Void->Float,
      readOutput:String->String->Bool,
      publishInput:String->String->Bool->Int64->Int64->Void,
      ?writeOutput:String->String->Bool->Void) {
    bus = new CellSignalBus([
      for (wire in wires) new CellSignalWire(wire.name, wire.from.controller, wire.to.controller, wire.to.port)
    ],
      simulationTime,
      readOutput,
      publishInput,
      writeOutput);
  }

  public function input(controller:String, channel:String):Null<EventValue> {
    var value = bus.input(controller, channel);
    return value == null ? null : EventValue.Digital(value);
  }

  public function inputFor(controller:String):String->Null<EventValue> return channel -> input(controller, channel);

  /** Output callback scoped to one cabinet; a robot mission cannot write a CNC-owned output. */
  public function outputFor(controller:String):String->Bool->Void return (name,
    value) -> bus.write(controller, name, value);

  public function writeControllerSignal(controller:String, name:String, value:Bool):Void
    bus.write(controller, name, value);

  public function feed():Void bus.feed();
  public function beforeReset():Void {}
  public function reset():Void bus.reset();
  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<Void->Void>):Void {}
}
