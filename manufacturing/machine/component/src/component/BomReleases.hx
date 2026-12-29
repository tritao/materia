package materia.machine.component;

import materia.project.JsonText;
import materia.project.Patterns;

/** One issued drawing revision, in chronological release order. */
typedef BomRelease = {
  var partNumber:String;
  var revision:String;
  var fingerprint:String;
  var date:String;
}

/** Version-one release records. A later record for a part supersedes an earlier one. */
class BomReleases {
  final latest:Map<String, BomRelease> = [];
  final seen:Map<String, Bool> = [];

  public function new(records:Array<BomRelease>) {
    if (records == null) throw "Release records are required";
    for (record in records) {
      if (record == null || record.partNumber == null || record.partNumber == ""
        || record.revision == null || !Patterns.compile("^[A-Z]+$").isMatch(record.revision)
        || record.fingerprint == null || !Patterns.compile("^[0-9a-f]{64}$").isMatch(record.fingerprint)
        || record.date == null
        || !Patterns.compile("^[0-9]{4}-[0-9]{2}-[0-9]{2}$").isMatch(record.date)) {
        throw "Invalid BOM release record";
      }
      final key = record.partNumber + "|" + record.revision;
      if (seen.exists(key)) throw 'Duplicate BOM release: $key';
      final previous = latest.get(record.partNumber);
      if (previous != null
        && previous.date > record.date) {
        throw 'BOM releases are not chronological: ${record.partNumber}';
      }
      seen.set(key, true);
      latest.set(record.partNumber, {
        partNumber: record.partNumber,
        revision: record.revision,
        fingerprint: record.fingerprint,
        date: record.date
      });
    }
  }

  public static function parse(json:String):BomReleases {
    final document = JsonText.parse(json, "BOM releases").asObject();
    if (document == null || document.int("version") != 1)
      throw "Unsupported BOM release schema";
    final raw = document.array("releases");
    if (raw == null) throw "Unsupported BOM release schema";
    final records:Array<BomRelease> = [];
    for (entry in raw) {
      final row = entry.asObject();
      if (row == null) throw "Invalid BOM release record";
      final partNumber = row.string("partNumber");
      final revision = row.string("revision");
      final fingerprint = row.string("fingerprint");
      final date = row.string("date");
      if (partNumber == null || revision == null || fingerprint == null
        || date == null) {
        throw "Invalid BOM release record";
      }
      records.push({
        partNumber: partNumber,
        revision: revision,
        fingerprint: fingerprint,
        date: date
      });
    }
    return BomReleases(records);
  }

  public function find(partNumber:String):Null<BomRelease> return latest.get(partNumber);
}
