package codes.pt;

import std.text.TextCursor;

/**
  What the house model cannot know: the plot, the owner and the authors. It lives in a file of its own, because one
  design serves many plots and personal details do not belong in the model.
**/
class SubmissionDetails {
  static final keys = ["requerente", "morada", "local", "data", "obra", "pedido", "titulo", "coordenador"];
  static inline final blank = "____________";

  final values:Map<String, String> = [];

  function new() {}

  /** Lines of `key = value`. `autor.electrical` and its like name the author of each project. Lines with # are notes. */
  public static function parse(text:String):Result<SubmissionDetails, String> {
    final result = new SubmissionDetails();
    for (line in text.split("\n")) {
      final entry = line.trim();
      if (entry == "" || entry.startsWith("#")) continue;
      final at = entry.find("=");
      if (at == null || at.equals(entry.startIndex())) return Err('Expected key = value, not "$entry"');
      final key = entry.slice(entry.startIndex(), at).trim();
      final value = entry.slice(entry.indexAfter(at)).trim();
      final cursor = new TextCursor(key);
      final author = cursor.skipText("autor.") && Specialty.find(key.slice(cursor.index())) != null;
      if (!author && !keys.contains(key)) return Err('Unknown submission detail "$key"');
      if (result.values.exists(key)) return Err('Duplicate submission detail "$key"');
      if (value != "") result.values.set(key, value);
    }
    return Ok(result);
  }

  public function get(key:String):String return values.get(key) ?? blank;
  public function known(key:String):Bool return values.exists(key);
  public function or(key:String, fallback:String):String return values.get(key) ?? fallback;

  /** Annex VI asks every drawing for the applicant, place, date and author. */
  public function titled(specialty:String):Bool
    return !["requerente", "local", "data", "autor." + specialty].exists(key -> !known(key));
}
