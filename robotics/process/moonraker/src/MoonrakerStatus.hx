package materia.process.moonraker;

import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** One heater as Moonraker reports it, degrees Celsius. */
struct MoonrakerHeater {
  public final temperature:Float;
  public final target:Float;
}

/** Snapshot fields for constructing a `MoonrakerStatus`. */
typedef MoonrakerStatusSpec = {
  state:String,
  filename:String,
  progress:Float,
  position:Array<Float>,
  velocity:Float,
  extruderVelocity:Float,
  queuedPosition:Array<Float>,
  extruder:MoonrakerHeater,
  bed:MoonrakerHeater,
  message:String,
  ?klippyState:String,
  ?klippyMessage:String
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

  public function new(spec:MoonrakerStatusSpec) {
    state = spec.state;
    filename = spec.filename;
    progress = spec.progress;
    position = spec.position;
    velocity = spec.velocity;
    extruderVelocity = spec.extruderVelocity;
    queuedPosition = spec.queuedPosition;
    extruder = spec.extruder;
    bed = spec.bed;
    message = spec.message;
    klippyState = spec.klippyState ?? "";
    klippyMessage = spec.klippyMessage ?? "";
  }

  /** Whether a file is being printed, paused or not. */
  public function busy():Bool return state == "printing" || state == "paused";

  /** Klipper has stopped, and does nothing until its firmware is restarted. */
  public function halted():Bool return klippyState == "shutdown" || klippyState == "error";

  /** The objects and fields that `fromObjects` reads, as a subscription (`null` fields would mean all of an object's). */
  public static function subscription():JsonObject return JsonObject.of([
    JsonField("motion_report",
      List([Text("live_position"), Text("live_velocity"), Text("live_extruder_velocity")])),
    JsonField("toolhead", List([Text("position")])),
    JsonField("extruder", List([Text("temperature"), Text("target")])),
    JsonField("heater_bed", List([Text("temperature"), Text("target")])),
    JsonField("print_stats", List([Text("state"), Text("filename"), Text("message")])),
    JsonField("virtual_sdcard", List([Text("progress")])),
    JsonField("webhooks", List([Text("state"), Text("state_message")]))
  ]);

  /** The same asked of an HTTP `printer/objects/query`. */
  public static inline final QUERY:String =
    "/printer/objects/query?motion_report=live_position,live_velocity,live_extruder_velocity"
    + "&toolhead=position&extruder=temperature,target&heater_bed=temperature,target&print_stats=state,filename,message"
    + "&virtual_sdcard=progress&webhooks=state,state_message";

  static function number(source:Null<JsonObject>, name:String, fallback:Float = 0.0):Float {
    final value = source?.field(name);
    if (value == null || value == JsonValue.Null) return fallback;
    final parsed = value.asNumber();
    if (parsed == null) throw 'Moonraker field "$name" is not a number';
    return parsed;
  }

  static function text(source:Null<JsonObject>, name:String, fallback:String = ""):String {
    final value = source?.field(name);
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
    final raw = source?.field(name);
    final result = fallback?.copy() ?? [0.0, 0.0, 0.0, 0.0];
    if (raw == null || raw == JsonValue.Null) return result;
    final list = raw.asList();
    if (list == null) throw 'Moonraker field "$name" is not a list';
    for (index in 0...Math.min(4, list.length).toInt()) {
      final n = list[index].asNumber();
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
    final report = status.object("motion_report");
    final toolhead = status.object("toolhead");
    final extruder = status.object("extruder");
    final bed = status.object("heater_bed");
    final stats = status.object("print_stats");
    final webhooks = status.object("webhooks");
    final p = previous;
    return MoonrakerStatus({
      state: text(stats, "state", p?.state ?? ""),
      filename: text(stats, "filename", p?.filename ?? ""),
      progress: number(status.object("virtual_sdcard"), "progress", p?.progress ?? 0.0),
      position: coordinates(report, "live_position", p?.position),
      velocity: number(report, "live_velocity", p?.velocity ?? 0.0),
      extruderVelocity: number(report, "live_extruder_velocity", p?.extruderVelocity ?? 0.0),
      queuedPosition: coordinates(toolhead, "position", p?.queuedPosition),
      extruder: MoonrakerHeater(temperature: number(extruder, "temperature", p?.extruder?.temperature ?? 0.0),
        target: number(extruder, "target", p?.extruder?.target ?? 0.0)),
      bed: MoonrakerHeater(temperature: number(bed, "temperature", p?.bed?.temperature ?? 0.0),
        target: number(bed, "target", p?.bed?.target ?? 0.0)),
      message: text(stats, "message", p?.message ?? ""),
      klippyState: text(webhooks, "state", p?.klippyState ?? ""),
      klippyMessage: text(webhooks, "state_message", p?.klippyMessage ?? "")
    });
  }

  /** Reads a reply to `QUERY`; a malformed reply is refused. */
  public static function parse(reply:JsonValue, ?previous:MoonrakerStatus):MoonrakerStatus {
    final root = reply.asObject();
    final result = root?.object("result");
    final status = result?.object("status");
    if (status == null) throw "Moonraker status reply has no result.status";
    return fromObjects(status, previous);
  }
}
