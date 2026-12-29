package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Roof;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;

struct RoofClimate {
  public final name:String;
  public final outside:Float;
  /** Highest acceptable relative humidity at the panel underside. */
  public final limit:Float;
}

/** A ceiling, the loft over it and the roof panel, with resistances below and above the loft air. */
struct LoftSection {
  public final roof:Roof;
  public final ceiling:Assembly;
  public final below:Float;
  public final above:Float;
  /** An open rim lets outside air into the loft, so the panel no longer counts. */
  public final closed:Bool;

  /** W/m²K from room to outside. */
  public function transmittance():Float return 1 / (closed ? below + above : below);
}

/** Steady one-dimensional screen of the loft under a metal-faced panel. The
    ceiling is assumed leaky, so loft air carries the same moisture as the rooms.
    It covers neither junctions, clear-sky cooling, nor moisture stored in materials. */
class RoofMoistureReview {
  public static inline final INSIDE = 20.0;
  static final CLIMATES:ReadonlyArray<RoofClimate> = [
    RoofClimate("coldest-month-mean", 10.3, 80),
    RoofClimate("cold-spell", 5, 100),
    RoofClimate("freezing-night", 0, 100)
  ];

  /** Saturation pressure over water in Pa. */
  public static function saturation(t:Float):Float return 610.5 * Math.exp(17.269 * t / (237.3 + t));

  /** Room vapour pressure for an ordinary dwelling. The excess over outside air falls to nil at 20 °C. */
  public static function room(outside:Float):Float
    return 0.85 * saturation(outside) + 810 * Math.max(0, Math.min(1, (20 - outside) / 20));

  static function show(n:Float):String return '${n.roundTo(2)}';

  /** One section for each roof and kind of ceiling. */
  public static function sections(plan:Plan):Result<Array<LoftSection>, String> {
    final film = HeatResistance.INSIDE;
    final result:Array<LoftSection> = [];
    for (roof in plan.building.roofs) {
      final cover = roof.spec.cassetteCover;
      final resistance = cover == null || cover.layers.length != 1 ? null
        : HeatResistance.roofPanelResistance(cover.layers[0].material);
      if (resistance == null) return Err('Roof #${roof.spec.id} needs a catalogue panel for its thermal resistance');
      final trim = roof.spec.trim;
      final closed = trim != null && trim.rim.length > 0 && roof.spec.ventGap == 0;
      final seen:Map<String, Bool> = [];
      for (parts in plan.building.roomCeilings) {
        for (part in parts) {
          final ceiling = part.assembly;
          if (ceiling == null || seen.exists(ceiling.id)) continue;
          seen.set(ceiling.id, true);
          // Two still-air films bound the loft on each side of the ceiling and panel.
          final below = 2 * film + try HeatResistance.layers(ceiling.layers);
          result.push(LoftSection(roof, ceiling, below, film + resistance + HeatResistance.OUTSIDE, closed));
        }
      }
    }
    return Ok(result);
  }

  public static function csv(plan:Plan):Result<String, String> {
    final out = StringBuilder();
    out.append("roof,ceiling,climate,outside_c,loft_c,panel_underside_c,room_pa,underside_rh_pct,limit_pct,"
      + "u_w_m2k,rim,status\n");
    for (section in try sections(plan)) {
      for (c in CLIMATES) {
        final flux = (INSIDE - c.outside) / (section.below + section.above);
        final loft = INSIDE - flux * section.below;
        final face = loft - flux * HeatResistance.INSIDE;
        final vapour = room(c.outside);
        final rh = 100 * vapour / saturation(face);
        out.append('${section.roof.spec.id},${section.ceiling.id},${c.name},${show(c.outside)},${show(loft)},'
          + '${show(face)},${show(vapour)},${show(rh)},${show(c.limit)},${show(section.transmittance())},'
          + '${section.closed ? "closed" : "open"},${section.closed && rh <= c.limit ? "OK" : "REVIEW"}\n');
      }
    }
    return Ok(out.toString());
  }
}
