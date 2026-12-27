package materia.casting;

import materia.casting.InsertHole.InsertThread;
import materia.casting.InsertHole.InsertThreadHand;
import materia.casting.InsertHole.InsertThreadProfile;

/** Shared nominal thread encoding for source bores and real external screws. */
class InsertThreadCodec {
  public static function snapshot(t:std.json.JsonValue):InsertThread {
    final obj = CastingRecordCodec.requireObject(t, "insert thread");
    CastingRecordCodec.jsonFields(obj,
      ["designation", "majorDiameter", "pitch", "starts", "hand", "internal", "toleranceClass", "profile"]);
    final hand = switch CastingRecordCodec.jsonString(obj, "hand") {
      case "right":
        Right;
      case "left":
        Left;
      default:
        throw "Invalid thread hand";
    };
    final profile = switch CastingRecordCodec.jsonString(obj, "profile") {
      case "metric":
        Metric;
      case "trapezoidal":
        Trapezoidal;
      case "acme":
        Acme;
      case "ball":
        Ball;
      default:
        throw "Invalid thread profile";
    };
    final starts = CastingRecordCodec.jsonNumber(obj, "starts");
    final internal = CastingRecordCodec.jsonOptionalBool(obj, "internal");
    if (starts != Math.floor(starts) || internal == null) throw "Invalid thread specification";
    final thread:InsertThread = {
      designation: CastingRecordCodec.jsonString(obj, "designation"),
      majorDiameter: CastingRecordCodec.jsonNumber(obj, "majorDiameter"),
      pitch: CastingRecordCodec.jsonNumber(obj, "pitch"),
      starts: starts.toInt(),
      hand: hand,
      internal: internal,
      toleranceClass: CastingRecordCodec.jsonString(obj, "toleranceClass"),
      profile: profile
    };
    if (thread.designation.trim() == ""
      || thread.toleranceClass.trim() == "" || thread.majorDiameter <= 0 || thread.pitch <= 0
      || thread.starts < 1 || !Math.isFinite(thread.pitch * thread.starts)) {
      throw "Invalid insert thread";
    }
    return thread;
  }
}
