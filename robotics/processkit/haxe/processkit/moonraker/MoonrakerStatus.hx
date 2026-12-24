package processkit.moonraker;

import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** One heater as Moonraker reports it, degrees Celsius. */
struct MoonrakerHeater {
  public final temperature:Float;
  public final target:Float;
}

/**
 * What a Klipper machine reports through Moonraker (`printer/objects/query`, or the `printer.objects.subscribe`
 * updates over the WebSocket): where the toolhead is, the heaters and the state of the print. Lengths are the machine's,
 * millimetres.
 *
 * The toolhead's position comes from `motion_report.live_position`, where the nozzle is now. `toolhead.position` is the
 * end of the last move queued, which runs ahead of the nozzle by everything Klipper has planned but not yet stepped (a
 * fraction of a second to seconds); it is kept apart as `queuedPosition` and a twin must not follow it.
 */
class MoonrakerStatus {
  /** `standby`, `printing`, `paused`, `complete`, `cancelled` or `error`. */
  public final state:String;
  public final filename:String;
  /** Fraction of the file printed, 0 to 1. */
  public final progress:Float;
  /** The nozzle's x, y and z and the extruder's position now (`motion_report.live_position`). */
  public final position:Array<Float>;
  /** The toolhead's speed and the extruder's, millimetres per second (`live_velocity`, `live_extruder_velocity`). */
  public final velocity:Float;
  public final extruderVelocity:Float;
  /** Where the last queued move ends (`toolhead.position`): ahead of `position`. */
  public final queuedPosition:Array<Float>;
  public final extruder:MoonrakerHeater;
  public final bed:MoonrakerHeater;
  /** Why the print failed, when it did (`print_stats.message`). */
  public final message:String;
  /** Klipper's own state (`ready`, `startup`, `shutdown`, `error`; empty when it is not reported) and its explanation. */
  public final klippyState:String;
  public final klippyMessage:String;

  public function new(state:String,
      filename:String,
      progress:Float,
      position:Array<Float>,
      velocity:Float,
      extruderVelocity:Float,
      queuedPosition:Array<Float>,
      extruder:MoonrakerHeater,
      bed:MoonrakerHeater,
      message:String,
      klippyState:String = "",
      klippyMessage:String = "") {
    this.state = state;
    this.filename = filename;
    this.progress = progress;
    this.position = position;
    this.velocity = velocity;
    this.extruderVelocity = extruderVelocity;
    this.queuedPosition = queuedPosition;
    this.extruder = extruder;
    this.bed = bed;
    this.message = message;
    this.klippyState = klippyState;
    this.klippyMessage = klippyMessage;
  }

  /** Whether a file is being printed, paused or not. */
  public function busy():Bool return state == "printing" || state == "paused";

  /** Klipper has stopped, and does nothing until its firmware is restarted. */
  public function halted():Bool return klippyState == "shutdown" || klippyState == "error";

  /** The objects and fields that `fromObjects` reads, as a subscription (`null` fields would mean all of an object's). */
  public static function subscription():JsonObject return JsonObject.of([
    new JsonField("motion_report",
      List([Text("live_position"), Text("live_velocity"), Text("live_extruder_velocity")])),
    new JsonField("toolhead", List([Text("position")])),
    new JsonField("extruder", List([Text("temperature"), Text("target")])),
    new JsonField("heater_bed", List([Text("temperature"), Text("target")])),
    new JsonField("print_stats", List([Text("state"), Text("filename"), Text("message")])),
    new JsonField("virtual_sdcard", List([Text("progress")])),
    new JsonField("webhooks", List([Text("state"), Text("state_message")]))
  ]);

  /** The same asked of an HTTP `printer/objects/query`. */
  public static inline var QUERY:String =
    "/printer/objects/query?motion_report=live_position,live_velocity,live_extruder_velocity"
    + "&toolhead=position&extruder=temperature,target&heater_bed=temperature,target&print_stats=state,filename,message"
    + "&virtual_sdcard=progress&webhooks=state,state_message";

  static function number(source:Null<JsonObject>, name:String, fallback:Float = 0.0):Float {
    var value = source == null ? null : source.field(name);
    if (value == null || value == JsonValue.Null) return fallback;
    var parsed = value.asNumber();
    if (parsed == null) throw 'Moonraker field "$name" is not a number';
    return parsed;
  }

  static function text(source:Null<JsonObject>, name:String, fallback:String = ""):String {
    var value = source == null ? null : source.field(name);
    if (value == null) return fallback;
    return switch value {
      case Null: fallback;
      case Text(s): s;
      case Bool(b): b ? "true" : "false";
      case Integer(i): '$i';
      case Number(n): '$n';
      case _: value.toString();
    };
  }

  static function coordinates(source:Null<JsonObject>, name:String, ?fallback:Array<Float>):Array<Float> {
    var raw = source == null ? null : source.field(name);
    var result = fallback == null ? [0.0, 0.0, 0.0, 0.0] : fallback.copy();
    if (raw == null || raw == JsonValue.Null) return result;
    var list = raw.asList();
    if (list == null) throw 'Moonraker field "$name" is not a list';
    for (index in 0...Math.min(4, list.length).toInt()) {
      var n = list[index].asNumber();
      if (n == null) throw 'Moonraker field "$name" holds a non-number';
      result[index] = n;
    }
    return result;
  }

  /**
   * Reads the `status` object of a query reply or the merged state of a subscription. What the machine left out keeps its
   * value in `previous` (the last status read), or is zero or empty when there is none: a field that is not in a reply is not
   * a reading of zero.
   */
  public static function fromObjects(status:JsonObject, ?previous:MoonrakerStatus):MoonrakerStatus {
    var report = status.object("motion_report"), toolhead = status.object("toolhead");
    var extruder = status.object("extruder"), bed = status.object("heater_bed");
    var stats = status.object("print_stats"), webhooks = status.object("webhooks");
    var p = previous;
    return new MoonrakerStatus(text(stats, "state", p == null ? "" : p.state),
      text(stats, "filename", p == null ? "" : p.filename),
      number(status.object("virtual_sdcard"), "progress", p == null ? 0.0 : p.progress),
      coordinates(report, "live_position", p == null ? null : p.position),
      number(report, "live_velocity", p == null ? 0.0 : p.velocity),
      number(report, "live_extruder_velocity", p == null ? 0.0 : p.extruderVelocity),
      coordinates(toolhead, "position", p == null ? null : p.queuedPosition),
      new MoonrakerHeater(temperature: number(extruder, "temperature", p == null ? 0.0 : p.extruder.temperature),
      target: number(extruder, "target", p == null ? 0.0 : p.extruder.target)),
      new MoonrakerHeater(temperature: number(bed, "temperature", p == null ? 0.0 : p.bed.temperature),
      target: number(bed, "target", p == null ? 0.0 : p.bed.target)),
      text(stats, "message", p == null ? "" : p.message),
      text(webhooks, "state", p == null ? "" : p.klippyState),
      text(webhooks, "state_message", p == null ? "" : p.klippyMessage));
  }

  /** Reads a reply to `QUERY`; a malformed reply is refused. */
  public static function parse(reply:JsonValue, ?previous:MoonrakerStatus):MoonrakerStatus {
    var root = reply.asObject();
    var result = root == null ? null : root.object("result");
    var status = result == null ? null : result.object("status");
    if (status == null) throw "Moonraker status reply has no result.status";
    return fromObjects(status, previous);
  }
}
