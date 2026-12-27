package materia.casting;

import materia.casting.CastingInput.CastingTextInput;
import materia.casting.InsertHole;
import materia.casting.InsertHole.InsertHoleCodec;

import std.json.JsonValue;

/** Receiver drilling belongs to the finished casting, never the pour cavity.
 * insertId names the separately itemised steel installed after cure. */
typedef PostCureBond = {
  var insertId:String;
  var receiver:InsertHole;
  var adhesive:CastingTextInput;
}

class PostCureBonds {
  public static function records(bonds:Array<PostCureBond>):Array<JsonValue>
    return [for (bond in bonds) materia.project.CanonicalJson.toJsonValue({
      insertId: bond.insertId,
      receiver: bond.receiver,
      adhesive: CastingInput.CastingInputs.textRecord(bond.adhesive)
    })];

  public static function snapshot(raw:JsonValue):Array<PostCureBond> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid post-cure bond list";
    final result:Array<PostCureBond> = [];
    final seen = Map<String, Bool>();
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "post-cure bond");
      CastingRecordCodec.jsonFields(row, ["insertId", "receiver", "adhesive"]);
      final id = CastingRecordCodec.jsonString(row, "insertId");
      CastingFeatureCodec.identifier(id);
      if (seen.exists(id)) throw "Duplicate post-cure insert: " + id;
      seen.set(id, true);
      final receiver = CastingRecordCodec.jsonField(row, "receiver");
      final hole = InsertHoleCodec.snapshot(JsonValue.List([receiver ?? JsonValue.Null]))[0];
      if (hole.thread != null || hole.extent != Blind
        || hole.counterbore != null || hole.relief != null) {
        throw "Bonded receiver must be a plain blind bore: " + id;
      }
      final adhesive = CastingRecordCodec.jsonField(row, "adhesive");
      result.push({
        insertId: id,
        receiver: hole,
        adhesive: CastingInput.CastingInputs.text(adhesive ?? JsonValue.Null)
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.insertId, b.insertId));
    return result;
  }
}
