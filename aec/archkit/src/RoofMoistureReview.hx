package archkit;

import framingkit.RoofPanelLayout;
import std.text.StringBuilder;

struct RoofClimate {
  public final name:String;
  public final outside:Float;
  /** Highest acceptable relative humidity at the panel underside. */
  public final limit:Float;
}

/** Steady one-dimensional screen of the loft under a metal-faced panel. The
    ceiling is assumed leaky, so loft air carries the same moisture as the rooms.
    It covers neither junctions, clear-sky cooling, nor moisture stored in materials. */
class RoofMoistureReview {
  public static inline final INSIDE = 20.0;
  static final CLIMATES = [
    new RoofClimate("coldest-month-mean", 10.3, 80),
    new RoofClimate("cold-spell", 5, 100),
    new RoofClimate("freezing-night", 0, 100)
  ];
  static inline final FILM = 0.10;
  static inline final OUTER_FILM = 0.04;

  /** Saturation pressure over water in Pa. */
  public static function saturation(t:Float):Float return 610.5 * Math.exp(17.269 * t / (237.3 + t));

  /** Room vapour pressure for an ordinary dwelling. The excess over outside air falls to nil at 20 °C. */
  public static function room(outside:Float):Float
    return 0.85 * saturation(outside) + 810 * Math.max(0, Math.min(1, (20 - outside) / 20));

  static function conductivity(material:String):Null<Float> return switch material {
    case "Gypsum": 0.25;
    case "Mineral wool": 0.04;
    default: null;
  }

  static function show(n:Float):String return '${Math.fround(n * 100) / 100}';

  public static function csv(plan:Plan):Result<String, String> {
    final out = new StringBuilder();
    out.append("roof,ceiling,climate,outside_c,loft_c,panel_underside_c,room_pa,underside_rh_pct,limit_pct,"
      + "u_w_m2k,rim,status\n");
    for (roof in plan.building.roofs) {
      final cover = roof.spec.cassetteCover;
      final product = cover == null || cover.layers.length != 1 ? null
        : RoofPanelLayout.catalog().find(p -> p.material == cover.layers[0].material);
      if (product == null) return Err('Moisture review needs a catalogue panel on roof #${roof.spec.id}');
      final trim = roof.spec.trim;
      final closed = trim != null && trim.rim.length > 0 && roof.spec.ventGap == 0;
      final seen:Map<String, Bool> = [];
      for (parts in plan.building.roomCeilings) for (part in parts) {
        final ceiling = part.assembly;
        if (ceiling == null || seen.exists(ceiling.id)) continue;
        seen.set(ceiling.id, true);
        // Two still-air films bound the loft on each side of the ceiling and panel.
        var below = 2 * FILM;
        for (layer in ceiling.layers) {
          final k = conductivity(layer.material);
          if (k == null) return Err('Missing conductivity for ${layer.material}');
          below += layer.thickness / 1000 / k;
        }
        final above = FILM + product.resistance + OUTER_FILM;
        // An open rim lets outside air into the loft, so the panel no longer counts.
        final u = 1 / (closed ? below + above : below);
        for (c in CLIMATES) {
          final flux = (INSIDE - c.outside) / (below + above);
          final loft = INSIDE - flux * below, face = loft - flux * FILM;
          final vapour = room(c.outside), rh = 100 * vapour / saturation(face);
          out.append('${roof.spec.id},${ceiling.id},${c.name},${show(c.outside)},${show(loft)},${show(face)},'
            + '${show(vapour)},${show(rh)},${show(c.limit)},${show(u)},${closed ? "closed" : "open"},'
            + '${closed && rh <= c.limit ? "OK" : "REVIEW"}\n');
        }
      }
    }
    return Ok(out.toString());
  }
}
