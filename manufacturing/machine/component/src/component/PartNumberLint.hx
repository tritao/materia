package materia.machine.component;

import materia.project.Patterns;

/** Report violations without changing a component's identity. */
class PartNumberLint {
  public static inline final MAX_LENGTH = 48;

  public static function problems(number:String):Array<String> {
    final result:Array<String> = [];
    if (number == null || number == "") return ["empty part number"];
    if (number.byteLength() > MAX_LENGTH) result.push("longer than " + MAX_LENGTH + " characters");
    if (!Patterns.compile("^[A-Z0-9][A-Z0-9.\\-x/]*$").isMatch(number))
      result.push("invalid characters");
    if (number.toLowerCase().contains("null")) result.push("contains null");
    // Dimension.format rounds to at most three fractional places. This check
    // detects long decimal renderings bounded as a dimension. Dotted catalogue
    // identifiers such as 10.08.02.00203 are not decimal dimensions.
    if (Patterns.compile("(^|[-x/A-Z])[0-9]+\\.[0-9]{4,}($|[-x/A-Z])").isMatch(number))
      result.push("unformatted decimal");
    return result;
  }
}
