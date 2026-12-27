package materia.casting;

/** A source lifting attachment is a particular steel thread, not an insert.
 * Several attachments may share one plate; fixture and anchor holes are never
 * promoted to lifting points by their diameter, label or array order. */
typedef CastingLiftingPoint = {
  var id:String;
  var insertId:String;
  var holeId:String;
}

class CastingLiftingPoints {
  public static function records(points:Array<CastingLiftingPoint>):Array<CastingLiftingPoint> return [for (point in points)
    {
      id: point.id, insertId: point.insertId, holeId: point.holeId
    }];

  public static function snapshot(raw:std.json.JsonValue):Array<CastingLiftingPoint> {
    var rows = raw.asList();
    if (rows == null) throw "Invalid source lifting-point list";
    var result:Array<CastingLiftingPoint> = [];
    var ids = new Map<String, Bool>(), holes = new Map<String, Bool>();
    for (rowValue in rows) {
      var row = CastingRecordCodec.requireObject(rowValue, "source lifting point");
      CastingRecordCodec.jsonFields(row, ["id", "insertId", "holeId"]);
      var id = CastingRecordCodec.jsonString(row, "id"), insert = CastingRecordCodec.jsonString(row, "insertId");
      var hole = CastingRecordCodec.jsonString(row, "holeId");
      for (value in [id, insert, hole]) CastingFeatureCodec.identifier(value);
      if (ids.exists(id)) throw "Duplicate source lifting point: " + id;
      var key = insert + "/" + hole;
      if (holes.exists(key)) throw "Duplicate source lifting thread: " + key;
      ids.set(id, true);
      holes.set(key, true);
      result.push({id: id, insertId: insert, holeId: hole});
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  public static function validate(points:Array<CastingLiftingPoint>,
      inserts:Array<{id:String, role:InsertSpec.InsertRole, spec:InsertSpec}>):Void {
    for (point in points) {
      var rows = inserts.filter(insert -> insert.id == point.insertId);
      if (rows.length != 1 || rows[0].role
        != InsertSpec.InsertRole.LiftingMount) {
        throw "Lifting point needs a source lifting insert: " + point.id;
      }
      var spec = rows[0].spec;
      var occupied = InsertAnchorage.InsertAnchorageCodec.occupiedHoleIds(spec.anchorage);
      var holes = spec.holes.filter(hole -> hole.id == point.holeId);
      if (holes.length != 1 || holes[0].thread == null
        || occupied.contains(point.holeId)) {
        throw "Lifting point needs a source service thread: " + point.id;
      }
    }
  }
}
