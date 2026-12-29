import ReferenceHousing.HousingFeature;
import materia.cad.modeling.Vector;

/** A guide in the part frame: its points lie in a plane across the feature's approach, dropped along it. */
typedef BlendGuide = {points:Array<Vector>, closed:Bool};

/**
  Guides the program drops onto the part and the process plan times (DT9c), in the part frame.

  The Ø16 finisher's waterline laps step 20 mm down a wall; where something stands out below the wall's foot (the drum
  under the stem, a tab or the stem under the drum) it cannot come back in under a lap that was pushed off, and the
  roughing allowance stays on the wall above it. A rest lap runs the finisher once round the wall, just off it, its bottom
  resting on whatever stands below, and its side takes that allowance.

  Where the Ø6 ball (T05) finishes the housing's blends:

  - The drum–stem junction, from Op 1's socket index: loops round the stem from where the ball meets the stem wall out
    across the band the Ø16 finisher leaves in the concave corner (its radius), over the drum while its surface faces the
    spindle within `STEEPEST`.
  - Each tab's blend into the drum, from Op 2's tab index: lines along the drum's straight generators over the tab and
    the corners Op 1's finisher left round it.

  Lines are a stepover apart that leaves `SCALLOP` between ball passes on a surface square to the tool.
 **/
class DrillTapGuides {
  /** Cusp height left between ball passes, mm: a tenth of the blends' tolerance, a fine cosmetic finish. */
  public static inline final SCALLOP:Float = 0.01;
  /** The drum is finished from the socket index while its normal is within this of the tool axis, degrees. */
  public static inline final STEEPEST:Float = 75;
  /** Ball loops and rest laps keep this far off a wall the finisher has already cut, mm. */
  public static inline final WALL_CLEARANCE:Float = 0.02;
  /** Guide sampling along a loop or line, mm. */
  public static inline final STEP:Float = 0.25;

  public static function stepover(ball:Float):Float return 2 * Math.sqrt(SCALLOP * (2 * ball - SCALLOP));

  /** The furthest from the drum's crown the socket-index loops go, as the drum's half width there, mm. */
  public static function junctionReach():Float return ReferenceHousing.RADIUS * Math.sin(STEEPEST * Math.PI / 180);

  /** The finisher's rest lap round a contour feature's wall: the drum about Z, the stem about Y, its side off the wall by
   * `WALL_CLEARANCE`. */
  public static function restLap(feature:HousingFeature, tooling:DrillTapTooling):BlendGuide {
    final rho = ReferenceHousing.RADIUS + tooling.get("T03").diameter / 2 + WALL_CLEARANCE;
    final e = feature.entry;
    final n = Math.ceil(2 * Math.PI * rho / STEP);
    final stem = Math.abs(feature.approach.y) > 0.5;
    return {points: [for (i in 0...n) {
      final a = 2 * Math.PI * i / n;
      stem ? Vector(rho * Math.sin(a), e.y, rho * Math.cos(a)) : Vector(rho * Math.cos(a), rho * Math.sin(a),
        e.z);
    }], closed: true};
  }

  public static function ball(feature:HousingFeature, tooling:DrillTapTooling):Array<BlendGuide> {
    final ball = tooling.get("T05").diameter / 2;
    final band = tooling.get("T03").diameter / 2;
    final over = stepover(ball);
    final r = ReferenceHousing.RADIUS;
    return switch feature.kind {
      case "blend":
        // Loops about the stem axis (part Y), kept over the drum: |x| within the steepest reach, z on the drum.
        final out:Array<BlendGuide> = [];
        final reach = junctionReach();
        final loops = Math.ceil(band / over);
        for (k in 0...loops + 1) {
          final rho = r + ball + WALL_CLEARANCE + band * k / loops;
          final n = Math.ceil(2 * Math.PI * rho / STEP);
          var run:Array<Vector> = [];
          function close():Void {
            if (run.length >= 2) out.push({points: run, closed: false});
            run = [];
          }
          for (i in 0...n + 1) {
            // From +X, beyond the reach, so no run wraps past the start.
            final a = Math.PI / 2 + 2 * Math.PI * i / n;
            final x = rho * Math.sin(a);
            final z = rho * Math.cos(a);
            if (Math.abs(x) <= reach && z >= ReferenceHousing.REAR && z <= ReferenceHousing.FRONT)
              run.push(Vector(x, feature.entry.y, z));
            else close();
          }
          close();
        }
        out;
      case "tab removal":
        // Lines along part Z over a disc round the tab's axis: its radius and the corners the finisher left round it.
        final c = ReferenceHousing.BAR_CENTRE;
        final extent = ReferenceHousing.TAB_RADIUS + band;
        final lines = Math.ceil(2 * extent / over);
        final out:Array<BlendGuide> = [];
        for (k in 0...lines + 1) {
          final dy = -extent + 2 * extent * k / lines;
          final half = Math.sqrt(Math.max(0, extent * extent - dy * dy));
          if (half < STEP) continue;
          final from = k % 2 == 0 ? -half : half;
          out.push({
            points: [
              Vector(feature.entry.x, c.y + dy, c.z + from),
              Vector(feature.entry.x, c.y + dy, c.z - from)
            ],
            closed: false
          });
        }
        out;
      case other: throw 'No ball guides for $other';
    };
  }

  public static function length(guides:Array<BlendGuide>):Float {
    var total = 0.0;
    for (g in guides) {
      for (k in 1...g.points.length) total += g.points[k].subtract(g.points[k - 1]).length();
      if (g.closed) total += g.points[0].subtract(g.points[g.points.length - 1]).length();
    }
    return total;
  }
}
