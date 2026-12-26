package framingkit;

import framingkit.SheetPiece.SectionPoint;
import framingkit.SteelReconciliation.SupplyRoute;

/** Bought-in roof section. The outline is centred on the web, with its underside at zero. */
struct RoofSection {
  public final profile:String;
  public final depth:Float;
  public final width:Float;
  public final kgM:Float;
  /** Longest bay in mm accepted before an engineer sizes the member. */
  public final reach:Float;
  public final outline:Array<SectionPoint>;
  public final route:SupplyRoute;

  /** Z purlin with its top flange pointing up the slope. Coil mass before bend deductions. */
  static function zed(profile:String, web:Float, flange:Float, lip:Float, t:Float, reach:Float):RoofSection {
    final tip = flange - t / 2, h = t / 2;
    final outline = [
      new SectionPoint(-h, web), new SectionPoint(tip, web), new SectionPoint(tip, web - lip),
      new SectionPoint(tip - t, web - lip), new SectionPoint(tip - t, web - t), new SectionPoint(h, web - t),
      new SectionPoint(h, 0), new SectionPoint(-tip, 0), new SectionPoint(-tip, lip), new SectionPoint(t - tip, lip),
      new SectionPoint(t - tip, t), new SectionPoint(-h, t)
    ];
    // Sweeps need a counter-clockwise outline.
    outline.reverse();
    return new RoofSection(profile, web, 2 * tip, (web + 2 * (flange + lip)) * t * 7850 / 1e6, reach, outline,
      BoughtZed);
  }

  /** Hot-rolled I section. Mass includes the root fillets, which the outline leaves out. */
  static function rolled(profile:String, h:Float, b:Float, web:Float, flange:Float, kgM:Float,
      reach:Float):RoofSection {
    final x = b / 2, s = web / 2;
    return new RoofSection(profile, h, b, kgM, reach, [
      new SectionPoint(-x, 0), new SectionPoint(x, 0), new SectionPoint(x, flange), new SectionPoint(s, flange),
      new SectionPoint(s, h - flange), new SectionPoint(x, h - flange), new SectionPoint(x, h), new SectionPoint(-x, h),
      new SectionPoint(-x, h - flange), new SectionPoint(-s, h - flange), new SectionPoint(-s, flange),
      new SectionPoint(-x, flange)
    ], BoughtRolled);
  }

  internal static function channel(profile:String, reach:Float):RoofSection {
    final c = SteelPreset.catalog().find(p -> p.profile == profile) ?? throw new Exception('Missing $profile');
    final w = c.web, l = c.lip, t = c.thickness, a = -c.flange / 2, b = c.flange / 2;
    return new RoofSection(profile, w, c.flange, c.stockKg(1000), reach, [
      new SectionPoint(a, 0), new SectionPoint(b, 0), new SectionPoint(b, l), new SectionPoint(b - t, l),
      new SectionPoint(b - t, t), new SectionPoint(a + t, t), new SectionPoint(a + t, w - t),
      new SectionPoint(b - t, w - t), new SectionPoint(b - t, w - l), new SectionPoint(b, w - l),
      new SectionPoint(b, w), new SectionPoint(a, w)
    ], BoughtChannel);
  }

  public static final purlins = [zed("Z150-2.0", 150, 60, 20, 2, 4000)];
  public static final girders = [
    rolled("IPE160", 160, 82, 5, 7.4, 15.8, 4500),
    rolled("IPE200", 200, 100, 5.6, 8.5, 22.4, 6000)
  ];
  public static final carrier = channel("C90S41-0.838", 2400);
}
