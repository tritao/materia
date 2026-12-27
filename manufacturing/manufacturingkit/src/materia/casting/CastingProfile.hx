package materia.casting;

import materia.casting.CastingPrism.CastingPoint2;
import std.json.JsonValue;

enum abstract CastingCurveKind(String) to String {
  var Line = "line";
  var Arc = "arc";
}

class CastingCurveKinds {
  public static function read(token:String):CastingCurveKind return switch token {
    case "line": Line;
    case "arc": Arc;
    default: throw "Unknown profile curve kind: " + token;
  };
}

/** Directed exact curve. An arc stores its centre and signed sweep; a line
 * stores null/zero. A circle uses two distinct-ended half arcs. */
typedef CastingSegment = {
  var kind:CastingCurveKind;
  var start:CastingPoint2;
  var end:CastingPoint2;
  var center:Null<CastingPoint2>;
  var sweep:Float;
}

/** Strict neutral records. The containing feature owns schema versioning. */
class CastingProfileCodec {
  public static function snapshot(raw:JsonValue):Array<CastingSegment> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid casting profile";
    final result:Array<CastingSegment> = [];
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "casting profile segment");
      CastingRecordCodec.jsonFields(row, ["kind", "start", "end", "center", "sweep"]);
      final c = CastingRecordCodec.jsonField(row, "center");
      final start = CastingRecordCodec.jsonField(row, "start");
      final end = CastingRecordCodec.jsonField(row, "end");
      result.push({
        kind: CastingCurveKinds.read(CastingRecordCodec.jsonString(row, "kind")),
        start: point(start ?? JsonValue.Null),
        end: point(end ?? JsonValue.Null),
        center: c == null ? null : point(c),
        sweep: CastingRecordCodec.jsonNumber(row, "sweep")
      });
    }
    CastingProfileGeometry.validate(result);
    return result;
  }
  static function point(raw:JsonValue):CastingPoint2 {
    final obj = CastingRecordCodec.requireObject(raw, "casting profile point");
    CastingRecordCodec.jsonFields(obj, ["x", "y"]);
    return {x: CastingRecordCodec.jsonNumber(obj, "x"), y: CastingRecordCodec.jsonNumber(obj, "y")};
  }
}
