package processkit.moonraker;

import std.json.Json;

/** Typed transport, HTTP, and protocol failures for `MoonrakerClient`. */
enum MoonrakerError {
  InvalidConfig(message:String);
  Disconnected;
  QueueFull;
  HttpError(status:Int, reason:String, body:String);
  InvalidJson(message:String);
  Timeout;
  Transport(message:String);
  Protocol(message:String);
}

/** Human-readable formatting helpers for `MoonrakerError`. */
class MoonrakerErrors {
  /** Why the machine refused a request, from the body Moonraker answers errors with, or else the body itself. */
  static function reason(body:String):String {
    var message = switch Json.parse(body) {
      case Ok(value):
        var root = value.asObject();
        var error = root == null ? null : root.object("error");
        error == null ? null : error.string("message");
      case Err(_): null;
    };
    return message == null || message.length == 0 ? body : message;
  }

  public static function format(error:MoonrakerError):String return switch error {
    case InvalidConfig(message): message;
    case Disconnected: "Moonraker client is disconnected";
    case QueueFull: "Moonraker request queue exceeded";
    case HttpError(status, _, body): '${reason(body)} (Moonraker answered $status)';
    case InvalidJson(message): 'Invalid Moonraker JSON: $message';
    case Timeout: "Moonraker reply timed out";
    case Transport(message): message;
    case Protocol(message): message;
  };
}
