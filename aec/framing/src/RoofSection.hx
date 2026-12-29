package materia.framing;

import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelReconciliation.SupplyRoute;
import std.collections.ReadonlyArray;

/** Bought-in roof section. The outline is centred on the web, with its underside at zero. */
struct RoofSection {
  public final profile:String;
  public final depth:Float;
  public final width:Float;
  public final kgM:Float;
  /** Longest bay in mm accepted before an engineer sizes the member. */
  public final reach:Float;
  public final outline:ReadonlyArray<SectionPoint>;
  public final route:SupplyRoute;

  /** Z purlin with its top flange pointing up the slope. Coil mass before bend deductions. */
  static function zed(profile:String, web:Float, flange:Float, lip:Float, t:Float, reach:Float):RoofSection {
    final tip = flange - t / 2;
    final h = t / 2;
    final outline = [
      SectionPoint(-h, web), SectionPoint(tip, web), SectionPoint(tip, web - lip),
      SectionPoint(tip - t, web - lip), SectionPoint(tip - t, web - t), SectionPoint(h, web - t),
      SectionPoint(h, 0), SectionPoint(-tip, 0), SectionPoint(-tip, lip), SectionPoint(t - tip, lip),
      SectionPoint(t - tip, t), SectionPoint(-h, t)
    ];
    // Sweeps need a counter-clockwise outline.
    outline.reverse();
    return RoofSection(profile, web, 2 * tip, (web + 2 * (flange + lip)) * t * 7850 / 1e6, reach, outline,
      BoughtZed);
  }

  /** Hot-rolled I section. Mass includes the root fillets, which the outline leaves out. */
  static function rolled(profile:String, h:Float, b:Float, web:Float, flange:Float, kgM:Float,
      reach:Float):RoofSection {
    final x = b / 2;
    final s = web / 2;
    return RoofSection(profile, h, b, kgM, reach, [
      SectionPoint(-x, 0), SectionPoint(x, 0), SectionPoint(x, flange), SectionPoint(s, flange),
      SectionPoint(s, h - flange), SectionPoint(x, h - flange), SectionPoint(x, h), SectionPoint(-x, h),
      SectionPoint(-x, h - flange), SectionPoint(-s, h - flange), SectionPoint(-s, flange),
      SectionPoint(-x, flange)
    ], BoughtRolled);
  }

  internal static function channel(profile:String, reach:Float):RoofSection {
    final c = SteelPreset.catalog().find(p -> p.profile == profile) ?? throw Exception('Missing $profile');
    final w = c.web;
    final l = c.lip;
    final t = c.thickness;
    final a = -c.flange / 2;
    final b = c.flange / 2;
    return RoofSection(profile, w, c.flange, c.stockKg(1000), reach, [
      SectionPoint(a, 0), SectionPoint(b, 0), SectionPoint(b, l), SectionPoint(b - t, l),
      SectionPoint(b - t, t), SectionPoint(a + t, t), SectionPoint(a + t, w - t),
      SectionPoint(b - t, w - t), SectionPoint(b - t, w - l), SectionPoint(b, w - l),
      SectionPoint(b, w), SectionPoint(a, w)
    ], BoughtChannel);
  }

  public static final purlins:ReadonlyArray<RoofSection> = [zed("Z150-2.0", 150, 60, 20, 2, 4000)];
  public static final girders:ReadonlyArray<RoofSection> = [
    rolled("IPE160", 160, 82, 5, 7.4, 15.8, 4500),
    rolled("IPE200", 200, 100, 5.6, 8.5, 22.4, 6000)
  ];
  public static final carrier = channel("C90S41-0.838", 2400);
}
