package app;

import materia.project.SceneArtifact.SceneArtifactCellSignal;
import motionkit.event.EventValue;
import processkit.session.CellSignals;
import std.Int64;

/** Digital handshakes and measured analog values cross the same controller tick boundary. */
class CellSignalsChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function sameValue(actual:Null<EventValue>, expected:EventValue):Bool {
    if (actual == null) return false;
    return switch [actual, expected] {
      case [Digital(a), Digital(b)]: a == b;
      case [Analog(a), Analog(b)]: a == b;
      case [Process(na, va), Process(nb, vb)]: na == nb && va == vb;
      case _: false;
    };
  }

  public static function main():Void run();

  public static function run():Void {
    final wires:Array<SceneArtifactCellSignal> = [
      {
        name: "press.ready",
        from: {controller: "press", port: "ready"},
        to: {controller: "robot", port: "ready"},
        analog: false
      },
      {
        name: "press.ram_mm",
        from: {controller: "press", port: "ram"},
        to: {controller: "robot", port: "ram"},
        analog: true
      }
    ];
    var now = 0.0;
    var ready = false;
    var ram = 210.0;
    final samples:Array<EventValue> = [];
    final sequences:Array<Int64> = [];
    final stamps:Array<Int64> = [];
    final writes:Array<EventValue> = [];
    final bus = CellSignals(wires, () -> now,
      (_controller, name) -> name == "press.ready" ? Digital(ready) : Analog(ram),
      (_controller, _channel, value, sequence, stamp) -> {
        samples.push(value);
        sequences.push(sequence);
        stamps.push(stamp);
      }, (_controller, _channel, value) -> writes.push(value));
    check(bus.input("robot", "ram") == null, "no ram measurement is invented before the first tick");
    bus.feed();
    ready = true;
    ram = 198.25;
    now = 0.01;
    check(sameValue(bus.input("robot", "press.ram_mm"), Analog(210)), "ram changes wait for the next controller tick");
    bus.feed();
    check(sameValue(bus.input("robot", "ready"), Digital(true))
      && sameValue(bus.input("robot", "ram"), Analog(198.25)),
      "digital and analog wire values retain their types and units");
    check(sequences[2] == sequences[3] && stamps[2] == stamps[3] && stamps[3] == Int64.ofInt(10000000),
      "one controller image publishes coherent sequence and timestamp metadata");
    bus.writeControllerValue("press", "press.ram_mm", Analog(199.5));
    check(writes.length == 1 && sameValue(writes[0], Analog(199.5)),
      "typed analog outputs reach their owning controller");
    var rejected = false;
    try bus.writeControllerValue("robot", "press.ram_mm", Analog(1)) catch (_:Exception) rejected = true;
    check(rejected && writes.length == 1, "a robot cannot overwrite the press ram output");
    ram = Math.NaN;
    rejected = false;
    try bus.feed() catch (_:Exception) rejected = true;
    check(rejected && samples.length == 4 && sameValue(bus.input("robot", "ram"), Analog(198.25)),
      "a malformed measurement rejects the whole image before any wire is published");
    rejected = false;
    try bus.writeControllerValue("press", "press.ram_mm", Process("stroke", 1)) catch (_:Exception) rejected = true;
    check(rejected && writes.length == 1, "process commands are not scalar cell signals");
    bus.reset();
    check(bus.input("robot", "ram") == null, "reset discards the previous measured ram image");
    ram = 210;
    bus.feed();
    check(Int64.compare(sequences[4], sequences[3]) > 0,
      "the signal sequence keeps counting up through a reset, whatever order receivers reset in");
    var overridePublications = 0;
    var measuredOverride:Null<EventValue> = Digital(true);
    final overriddenBus = CellSignals([
      {
        name: "changer.locked",
        from: {controller: "press", port: "lock-copy"},
        to: {controller: "robot", port: "lock-sensor"},
        analog: false
      },
      {
        name: "press.ready",
        from: {controller: "press", port: "ready"},
        to: {controller: "robot", port: "ready"},
        analog: false
      }
    ],
      () -> 1.0,
      (_c, _n) -> Digital(false),
      (_c, _ch, _v, _seq, _st) -> overridePublications++,
      null,
      (controller, channel) -> controller == "robot" && channel == "changer.locked" ? {value: measuredOverride} : null);
    overriddenBus.feed();
    check(overridePublications == 1 && sameValue(overriddenBus.input("robot", "changer.locked"), Digital(true))
      && sameValue(overriddenBus.input("robot", "lock-sensor"), Digital(true)),
      "measured physical input overrides skip cabinet wire publication and resolve port aliases");
    measuredOverride = null;
    overriddenBus.feed();
    check(overridePublications == 2 && overriddenBus.input("robot", "changer.locked") == null
      && overriddenBus.input("robot", "lock-sensor") == null,
      "unavailable measured physical input stays null rather than falling back to cabinet wire values");
    println("Cell signal checks passed");
  }
}
