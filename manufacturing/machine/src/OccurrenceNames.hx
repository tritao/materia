package materia.machine.assembly;

import materia.project.Patterns;

/** Occurrences describe installed roles; geometry keys belong to component definitions. */
class OccurrenceNames {
  public static function problems(id:String):Array<String> {
    final result:Array<String> = [];
    if (id == null || id == "") return ["empty occurrence id"];
    if (Patterns.compile("[0-9a-fA-F]{8,}").isMatch(id))
      result.push("hexadecimal run of eight or more characters");
    if (Patterns.compile("([0-9]+\\.[0-9]*|\\.[0-9]+)").isMatch(id)) result.push("decimal coordinate");
    return result;
  }

  public static function requireReadable(ids:Array<String>):Void {
    final failures:Array<String> = [];
    for (id in ids) {
      final findings = problems(id);
      if (findings.length > 0) failures.push(id + ": " + findings.join(", "));
    }
    if (failures.length > 0) throw "Unreadable occurrence ids: " + failures.join("; ");
  }
}
