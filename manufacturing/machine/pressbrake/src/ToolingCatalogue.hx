package materia.machine.pressbrake;

/** Reference tooling for the 1600 mm demonstration press, from `tooling.hxon`.
 * Contact angles and R0.6 are the plan's reference values. Body dimensions are explicit
 * assumptions, rather than a manufacturer's drawing or a tooling strength rating.
 */
class ToolingCatalogue {
  @:processWide("immutable compile-time embedded press-brake tooling of value records")
  static final catalog = Embed.hxon<PressBrakeToolingCatalog>("../tooling.hxon");

  public static function punches():Array<PunchProfile> return [straight(), gooseneck(), acute()];

  public static function dies():Array<DieProfile> return [
    for (block in catalog.die) if (!block.raised) block.definition()
  ];

  public static function fourV():MultiVDieProfile return catalog.multiVDie[0].definition();

  /** Taller reference block provides clearance below downward folded flanges. */
  public static function raisedV12():DieProfile {
    final block = catalog.die.find(candidate -> candidate.raised);
    if (block == null) throw Exception("tooling.hxon has no raised die");
    return block.definition();
  }

  public static function straight():PunchProfile return punch("straight");

  public static function acute():PunchProfile return punch("acute");

  public static function gooseneck():PunchProfile return punch("gooseneck");

  static function punch(name:String):PunchProfile {
    final block = catalog.punch.find(candidate -> candidate.name == name);
    if (block == null) throw Exception('tooling.hxon has no "$name" punch');
    return block.definition();
  }
}
