package robotkit.control;

import std.Int64;

/** One digital wire between two controller cabinets: `name` is the source output, `toPort` the receiving input. */
class CellSignalWire {
  public final name:String;
  public final fromController:String;
  public final toController:String;
  public final toPort:String;

  public function new(name:String, fromController:String, toController:String, toPort:String) {
    if (name == null || name == "" || fromController == null || toController == null || toPort == null)
      throw "A cell signal wire needs a name, both controllers and a receiving port";
    if (fromController == toController) throw 'Cell signal "$name" wires controller "$fromController" to itself';
    this.name = name;
    this.fromController = fromController;
    this.toController = toController;
    this.toPort = toPort;
  }
}

/**
 * The digital wiring of a cell's controller cabinets. Each tick `feed` samples every source output and
 * publishes it as the receiving controller's input, so a change reaches the other cabinet on the next
 * controller tick, never within the tick that made it. Writes go only through the controller that owns
 * the output.
 */
class CellSignalBus {
  final wires:Array<CellSignalWire>;
  final readOutput:(String, String) -> Bool;
  final publishInput:(String, String, Bool, Int64, Int64) -> Void;
  final writeOutput:Null<(String, String, Bool) -> Void>;
  final simulationTime:() -> Float;
  final values = new Map<String, Bool>();
  var sequence = 0;

  /**
   * `readOutput(controller, name)` reads a source output; `publishInput(controller, name, on, sequence, stampNs)`
   * delivers it; `writeOutput(controller, name, on)`, when given, writes an owned output.
   */
  public function new(wires:Array<CellSignalWire>, simulationTime:() -> Float, readOutput:(String, String) -> Bool,
      publishInput:(String, String, Bool, Int64, Int64) -> Void, ?writeOutput:(String, String, Bool) -> Void) {
    for (wire in wires) {
      if (values.exists(wire.name)) throw 'Cell signal "${wire.name}" is wired twice';
      values.set(wire.name, false);
    }
    this.wires = wires.copy();
    this.simulationTime = simulationTime;
    this.readOutput = readOutput;
    this.publishInput = publishInput;
    this.writeOutput = writeOutput;
  }

  /** The value `controller` sees on `channel` (the wire name or its receiving port), or null when unwired. */
  public function input(controller:String, channel:String):Null<Bool> {
    for (wire in wires) {
      if (wire.toController == controller && (wire.name == channel || wire.toPort == channel))
        return values.get(wire.name) == true;
    }
    return null;
  }

  /** Writes output `name` of `controller`; another cabinet's output is refused. */
  public function write(controller:String, name:String, value:Bool):Void {
    var writer = writeOutput;
    if (writer == null) throw "This cell signal bus has no controller output writer";
    for (wire in wires) {
      if (wire.name == name) {
        if (wire.fromController != controller) throw 'Controller "$controller" does not own output "$name"';
        writer(controller, name, value);
        return;
      }
    }
    throw 'Unknown cell signal "$name"';
  }

  /** Samples every source output and publishes it to its receiving controller. */
  public function feed():Void {
    sequence++;
    var stamp = Int64.fromFloat(simulationTime() * 1e9);
    var number = Int64.ofInt(sequence);
    for (wire in wires) {
      var on = readOutput(wire.fromController, wire.name);
      values.set(wire.name, on);
      publishInput(wire.toController, wire.name, on, number, stamp);
    }
  }

  /** Clear wire values while runtime adapters retain their last external sensor samples. */
  public function reset():Void {
    // Publication sequence remains monotonic for the lifetime of this bus.
    for (wire in wires) values.set(wire.name, false);
  }
}
