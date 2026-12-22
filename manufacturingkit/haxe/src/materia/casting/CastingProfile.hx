package materia.casting;

import materia.casting.CastingPrism.CastingPoint2;

enum abstract CastingCurveKind(String) to String {
  var Line = "line";
  var Arc = "arc";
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
  public static function snapshot(raw:Dynamic):Array<CastingSegment> {
    var rows = CastingRecordCodec.asList(raw);
    if (rows == null) throw "Invalid casting profile";
    var result:Array<CastingSegment> = [];
    for (row in rows) {
      CastingFeatureCodec.fields(row, ["kind", "start", "end", "center", "sweep"]);
      var c = CastingRecordCodec.field(row, "center");
      result.push({
        kind: cast CastingRecordCodec.string(row, "kind"),
        start: point(CastingRecordCodec.field(row, "start")),
        end: point(CastingRecordCodec.field(row, "end")),
        center: c == null ? null : point(c),
        sweep: CastingRecordCodec.number(row, "sweep")
      });
    }
    CastingProfileGeometry.validate(result);
    return result;
  }
  static function point(raw:Dynamic):CastingPoint2 {
    CastingFeatureCodec.fields(raw, ["x", "y"]);
    return {x: CastingRecordCodec.number(raw, "x"), y: CastingRecordCodec.number(raw, "y")};
  }
}
