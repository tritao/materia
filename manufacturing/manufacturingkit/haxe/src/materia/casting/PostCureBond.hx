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
    var rows = raw.asList();
    if (rows == null) throw "Invalid post-cure bond list";
    var result:Array<PostCureBond> = [], seen = new Map<String, Bool>();
    for (rowValue in rows) {
      var row = CastingRecordCodec.requireObject(rowValue, "post-cure bond");
      CastingRecordCodec.jsonFields(row, ["insertId", "receiver", "adhesive"]);
      var id = CastingRecordCodec.jsonString(row, "insertId");
      CastingFeatureCodec.identifier(id);
      if (seen.exists(id)) throw "Duplicate post-cure insert: " + id;
      seen.set(id, true);
      var receiver = CastingRecordCodec.jsonField(row, "receiver");
      var hole = InsertHoleCodec.snapshot(JsonValue.List([receiver == null ? JsonValue.Null : receiver]))[0];
      if (hole.thread != null || hole.extent != Blind
        || hole.counterbore != null || hole.relief != null) throw "Bonded receiver must be a plain blind bore: " + id;
      var adhesive = CastingRecordCodec.jsonField(row, "adhesive");
      result.push({
        insertId: id,
        receiver: hole,
        adhesive: CastingInput.CastingInputs.text(adhesive == null ? JsonValue.Null : adhesive)
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.insertId, b.insertId));
    return result;
  }
}
