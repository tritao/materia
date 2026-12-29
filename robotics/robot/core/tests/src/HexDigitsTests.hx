import materia.robot.core.HexDigits;

/** Digests and controller ids are accepted only as whole hexadecimal texts of the exact length. */
class HexDigitsTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  public static function run():Void {
    check(HexDigits.isLower("09af", 4) && HexDigits.matches("09af", 4), "lowercase digits");
    check(!HexDigits.isLower("09AF", 4) && HexDigits.matches("09AF", 4),
      "capital digits only where either case is allowed");
    for (text in ["", "09a", "09aff", "09ag", " 9af", "09a\n", "09af\n"]) {
      check(!HexDigits.isLower(text, 4), 'lowercase check refuses "$text"');
      check(!HexDigits.matches(text, 4), 'either-case check refuses "$text"');
    }
  }
}
