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
    final rows = raw.asList();
    if (rows == null) throw "Invalid source lifting-point list";
    final result:Array<CastingLiftingPoint> = [];
    final ids = Map<String, Bool>();
    final holes = Map<String, Bool>();
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "source lifting point");
      CastingRecordCodec.jsonFields(row, ["id", "insertId", "holeId"]);
      final id = CastingRecordCodec.jsonString(row, "id");
      final insert = CastingRecordCodec.jsonString(row, "insertId");
      final hole = CastingRecordCodec.jsonString(row, "holeId");
      for (value in [id, insert, hole]) CastingFeatureCodec.identifier(value);
      if (ids.exists(id)) throw "Duplicate source lifting point: " + id;
      final key = insert + "/" + hole;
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
      final rows = inserts.filter(insert -> insert.id == point.insertId);
      if (rows.length != 1 || rows[0].role
        != InsertSpec.InsertRole.LiftingMount) {
        throw "Lifting point needs a source lifting insert: " + point.id;
      }
      final spec = rows[0].spec;
      final occupied = InsertAnchorage.InsertAnchorageCodec.occupiedHoleIds(spec.anchorage);
      final holes = spec.holes.filter(hole -> hole.id == point.holeId);
      if (holes.length != 1 || holes[0].thread == null
        || occupied.contains(point.holeId)) {
        throw "Lifting point needs a source service thread: " + point.id;
      }
    }
  }
}
