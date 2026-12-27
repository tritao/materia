package processkit.session;

import materia.project.SceneArtifact.SceneArtifactCellSignal;
import motionkit.event.EventValue;
import std.Int64;

/** Measured physical input override taking precedence over cabinet wire publication. */
typedef CellSignalInputOverride = {
  var value:Null<EventValue>;
}

/** Carries digital and analog cabinet outputs to the other controller on the next simulation tick. */
class CellSignals implements SessionMember {
  final wires:Array<SceneArtifactCellSignal>;
  final readOutput:(String, String) -> EventValue;
  final publishInput:(String, String, EventValue, Int64, Int64) -> Void;
  final writeOutput:Null<(String, String, EventValue) -> Void>;
  final simulationTime:() -> Float;
  final measuredInput:Null<(String, String) -> Null<CellSignalInputOverride>>;
  var values = new Map<String, EventValue>();
  var sequence = 0;

  public function new(wires:Array<SceneArtifactCellSignal>,
      simulationTime:() -> Float,
      readOutput:(String, String) -> EventValue,
      publishInput:(String, String, EventValue, Int64, Int64) -> Void,
      ?writeOutput:(String, String, EventValue) -> Void,
      ?measuredInput:(String, String) -> Null<CellSignalInputOverride>) {
    var seen = new Map<String, Bool>();
    for (wire in wires) {
      if (wire.from.controller == wire.to.controller)
        throw 'Cell signal "${wire.name}" wires controller "${wire.from.controller}" to itself';
      if (seen.exists(wire.name)) throw 'Cell signal "${wire.name}" is wired twice';
      seen.set(wire.name, true);
    }
    this.wires = wires.copy();
    this.simulationTime = simulationTime;
    this.readOutput = readOutput;
    this.publishInput = publishInput;
    this.writeOutput = writeOutput;
    this.measuredInput = measuredInput;
  }

  public function input(controller:String, channel:String):Null<EventValue> {
    var measured = measuredInput == null ? null : measuredInput(controller, channel);
    if (measured != null) return measured.value;
    for (wire in wires) {
      if (wire.to.controller == controller
        && (wire.name == channel || wire.to.port == channel)) {
        var canonical = measuredInput == null ? null : measuredInput(controller, wire.name);
        if (canonical != null) return canonical.value;
        return values.get(wire.name);
      }
    }
    return null;
  }

  public function inputFor(controller:String):(String) -> Null<EventValue> return channel -> input(controller, channel);

  /** Writes a declared digital wire at its source controller's process-output boundary. */
  public function writeSignal(name:String, value:Bool):Void {
    var writer = writeOutput;
    if (writer == null) throw "This cell signal bus has no controller output writer";
    for (wire in wires) {
      if (wire.name == name) {
        writer(wire.from.controller, wire.name, EventValue.Digital(value));
        return;
      }
    }
    throw 'Unknown cell signal "$name"';
  }

  /** Output callback scoped to one cabinet; a robot mission cannot write a CNC-owned output. */
  public function outputFor(controller:String):(String, Bool) -> Void return (name,
    value) -> writeControllerSignal(controller, name, value);

  /** Typed output callback for devices with measured values or numeric program selection. */
  public function valueOutputFor(controller:String):(String, EventValue) -> Void return (name,
    value) -> writeControllerValue(controller, name, value);

  public function writeControllerSignal(controller:String, name:String, value:Bool):Void
    writeControllerValue(controller, name, EventValue.Digital(value));

  /** Writes a typed process value through the cabinet that owns its wire. */
  public function writeControllerValue(controller:String, name:String, value:EventValue):Void {
    validateValue(name, value);
    var writer = writeOutput;
    if (writer == null) throw "This cell signal bus has no controller output writer";
    for (wire in wires) {
      if (wire.name == name) {
        if (wire.from.controller != controller) throw 'Controller "$controller" does not own output "$name"';
        writer(controller, wire.name, value);
        return;
      }
    }
    throw 'Unknown cell signal "$name"';
  }

  public function feed():Void {
    sequence++;
    var stamp = Int64.fromFloat(simulationTime() * 1e9);
    var number = Int64.ofInt(sequence);
    var image:Array<Null<EventValue>> = [];
    for (wire in wires) {
      if (measuredInput != null && measuredInput(wire.to.controller, wire.name) != null) {
        image.push(null);
        continue;
      }
      var value = readOutput(wire.from.controller, wire.name);
      validateValue(wire.name, value);
      switch value {
        case Analog(_) if (!wire.analog):
          throw 'Cell signal "${wire.name}" is digital but carries an analog value';
        case Digital(_) if (wire.analog):
          throw 'Cell signal "${wire.name}" is analog but carries a digital value';
        case _:
      }
      image.push(value);
    }
    for (index in 0...wires.length) {
      var value = image[index];
      if (value == null) continue;
      var wire = wires[index];
      values.set(wire.name, value);
      publishInput(wire.to.controller, wire.name, value, number, stamp);
    }
  }

  static function validateValue(name:String, value:EventValue):Void {
    switch value {
      case Digital(_):
      case Analog(number):
        if (!Math.isFinite(number)) throw 'Cell signal "$name" has a non-finite analog value';
      case Process(_, _):
        throw 'Cell signal "$name" requires a digital or analog value';
    }
  }

  public function beforeReset():Void {}

  /** Receiving runtimes keep their last sample sequence through a reset, so the bus sequence keeps counting up. */
  public function reset():Void {
    values.clear();
  }

  public function present():Void {}

  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}
