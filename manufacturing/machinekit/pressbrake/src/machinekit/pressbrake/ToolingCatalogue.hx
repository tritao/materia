package machinekit.pressbrake;

/** Reference tooling for the 1600 mm demonstration press.
 * Contact angles and R0.6 are the plan's reference values. Body dimensions are explicit
 * assumptions, rather than a manufacturer's drawing or a tooling strength rating.
 */
class ToolingCatalogue {
  public static function punches():Array<PunchProfile> return [straight(), gooseneck(), acute()];

  public static function dies():Array<DieProfile> return [for (opening in [8, 12, 16, 22])
    DieProfile('reference-v$opening-88-r1',
    DieGroove(opening, 88 * Math.PI / 180, 1),
    40,
    30)];

  public static function fourV():MultiVDieProfile return MultiVDieProfile("reference-four-v-8-12-16-22",
    60,
    [for (opening in [8, 12, 16, 22]) DieGroove(opening, 88 * Math.PI / 180, 1)]);

  /** Taller reference block provides clearance below downward folded flanges. */
  public static function raisedV12():DieProfile return DieProfile("reference-v12-raised-88-r1",
    DieGroove(12, 88 * Math.PI / 180, 1),
    40,
    50);

  public static function straight():PunchProfile return tapered("reference-straight-88-r06",
    Straight,
    88 * Math.PI / 180,
    100);

  public static function acute():PunchProfile return tapered("reference-acute-30-r06", Acute, Math.PI / 6, 100);

  static function tapered(id:String, kind:PunchKind, angle:Float, height:Float):PunchProfile {
    final radius = 0.6;
    final z = radius * (1 - Math.sin(angle / 2));
    final y = radius * Math.cos(angle / 2);
    final shoulderY = y + (15 - z) * Math.tan(angle / 2);
    return PunchProfile(id,
      kind,
      radius,
      angle,
      height,
      ToolProfilePolygon([
        ToolProfilePoint(-y, z),
        ToolProfilePoint(y, z),
        ToolProfilePoint(shoulderY, 15),
        ToolProfilePoint(8, 30),
        ToolProfilePoint(8, height),
        ToolProfilePoint(-8, height),
        ToolProfilePoint(-8, 30),
        ToolProfilePoint(-shoulderY, 15)
      ]));
  }

  public static function gooseneck():PunchProfile {
    final radius = 0.6;
    final angle = 88 * Math.PI / 180;
    final z = radius * (1 - Math.sin(angle / 2));
    final y = radius * Math.cos(angle / 2);
    final shoulderY = y + (15 - z) * Math.tan(angle / 2);
    return PunchProfile("reference-gooseneck-88-r06",
      Gooseneck,
      radius,
      angle,
      120,
      ToolProfilePolygon([
        ToolProfilePoint(-y, z),
        ToolProfilePoint(y, z),
        ToolProfilePoint(shoulderY, 15),
        ToolProfilePoint(20, 25),
        ToolProfilePoint(-5, 35),
        ToolProfilePoint(-5, 65),
        ToolProfilePoint(8, 80),
        ToolProfilePoint(8, 120),
        ToolProfilePoint(-8, 120),
        ToolProfilePoint(-20, 80),
        ToolProfilePoint(-20, 25),
        ToolProfilePoint(-shoulderY, 15)
      ]));
  }
}
