package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** Where the turret's disc sits on its carrier, derived from the pivot-to-spindle vector (`spindleX`, `spindleY`). */
typedef MillTurretGeometry = {
  /** Disc centre from the pivot, swung in. */
  var centreX:Float;
  var centreY:Float;
  /** Disc rotation on the carrier that turns pocket 0 to the spindle. */
  var base:Float;
}

/** Members of a swing turret tool changer (`MillToolTurret`), each in its own frame with Z up the spindle:
 * - bracket: origin on the pivot axis at the pocket plane, reaching `bracketReachX` along -X to a column side face and
 *   `bracketReachY` along +Y over it;
 * - carrier: origin on the pivot axis, swung-in frame; an arm out to the disc centre with the index drive above it;
 * - disc: origin at its centre on the pocket plane, pocket 0 along +X.
 * The pocket plane is the BT30 V-flange's top face, so a held holder's gauge line lies on it.
 *
 * The disc centre lies a quarter turn counter-clockwise from the pivot-to-spindle line, `pitchRadius` from the spindle.
 * The arriving pocket then moves along its own mouth, and each mouth is cut as the flange swept along its real path
 * relative to the disc, so the swing never scrapes a held holder.
 */
class MillTurretPart extends MachineComponent {
  public static inline var DISC:Float = 10;
  /** Pocket channel width: BT30 V-flange Ø46 plus running clearance. */
  public static inline var POCKET:Float = 47;
  /** The bracket sits above the carrier arm (60–90 above the pocket plane). */
  public static inline var BRACKET_BOTTOM:Float = 100;

  static var recipe:Null<ComponentType>;
  public final role:String;

  public static function parameters():Array<ComponentParameter>
    return [
      P.choice("role", ["bracket", "carrier", "disc"], "disc"),
      P.count("pockets", 21),
      P.length("pitchRadius", 210),
      P.length("rim", 30),
      P.scalar("spindleX", -305),
      P.scalar("spindleY", -200),
      P.scalar("swingAngle", Math.PI / 2, 0.01, Math.PI - 0.01),
      P.length("driveRadius", 50),
      P.length("driveHeight", 120),
      P.length("bracketReachX", 75),
      P.length("bracketReachY", 270),
      P.length("bracketHeight", 60)
    ];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = new ComponentType("machinekit.milling.turret-part", parameters(),
      v -> new MillTurretPart(v))
      .numbered(v -> "TURRET-" + v.integer("pockets") + "-BT30-" + v.token("role").toUpperCase());
    return recipe;
  }

  public static function geometryOf(v:ComponentValues):MillTurretGeometry {
    var ex = v.number("spindleX"),
      ey = v.number("spindleY"),
      e = Math.sqrt(ex * ex + ey * ey),
      r = v.number("pitchRadius");
    if (!(e > r)) throw "Turret pivot must lie outside the pitch circle";
    var ux = -ey / e, uy = ex / e;
    return {centreX: ex + r * ux, centreY: ey + r * uy, base: Math.atan2(-uy, -ux)};
  }

  public function new(?overrides:ComponentValues) {
    var v = P.resolve(parameters(), overrides);
    role = v.token("role");
    if (v.integer("pockets") < 2 || 2 * Math.PI * v.number("pitchRadius") / v.integer("pockets") < POCKET + 10)
      throw "Turret pockets need room for BT30 flanges";
    geometryOf(v);
    super("TURRET-" + v.integer("pockets") + "-BT30-" + role.toUpperCase(), switch role {
      case "bracket": "Turret pivot bracket on the column side — assumed";
      case "carrier": "Turret swing carrier and index drive — assumed";
      default: "Turret disc, " + v.integer("pockets") + " BT30 pockets — assumed";
    }, role == "disc" ? "steel" : "cast iron", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  /** The spindle axis's path across the disc while the carrier swings in, disc frame, one point per degree. */
  function mouthPath():Array<Vector> {
    var g = geometryOf(values()), ex = parameterNumber("spindleX"), ey = parameterNumber("spindleY");
    var rim = parameterNumber("pitchRadius") + parameterNumber("rim") + POCKET / 2,
      swing = parameterNumber("swingAngle");
    var steps = Math.ceil(swing * 180 / Math.PI), out:Array<Vector> = [];
    for (i in 0...steps + 1) {
      // Carrier turned by `a` short of swung in: the fixed spindle sits at rot(-a)·E in the carrier frame.
      var a = swing * i / steps, c = Math.cos(-a), s = Math.sin(-a);
      var x = c * ex - s * ey - g.centreX, y = s * ex + c * ey - g.centreY;
      var cb = Math.cos(-g.base), sb = Math.sin(-g.base), p = new Vector(cb * x - sb * y, sb * x + cb * y, 0);
      if (Math.sqrt(p.x * p.x + p.y * p.y) > rim) break;
      out.push(p);
    }
    return out;
  }

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var g = geometryOf(values()),
      pitch = parameterNumber("pitchRadius"),
      rim = pitch + parameterNumber("rim"),
      n = values().integer("pockets");
    var arm = Math.sqrt(g.centreX * g.centreX + g.centreY * g.centreY);
    return switch role {
      case "bracket":
        // Above the carrier arm, so the arm swings underneath it; the carrier hub turns in its bore.
        var rx = parameterNumber("bracketReachX"),
          ry = parameterNumber("bracketReachY"),
          top = BRACKET_BOTTOM + parameterNumber("bracketHeight");
        Solids.cut(Solids.union([
          Solids.named(Part.cylinderSpan(60, BRACKET_BOTTOM, top), "hub"),
          Solids.named(Part.box(rx + 45, ry + 45,
            top - BRACKET_BOTTOM).translated(new Vector((45 - rx) / 2, (ry - 45) / 2, BRACKET_BOTTOM)), "arm")
        ]),
          [Solids.named(Part.cylinderSpan(41, BRACKET_BOTTOM - 1, top + 1), "pivot-bore")]);
      case "carrier":
        // Hub on the pivot, an arm along the pivot-to-centre line above the disc, and the index drive over the centre.
        var a = Math.atan2(g.centreY, g.centreX), beam = Part.box(arm, 60, 30).translated(new Vector(arm / 2, 0, 0));
        defer beam.close();
        Solids.union([
          Solids.named(Part.cylinderSpan(40, 5, BRACKET_BOTTOM + parameterNumber("bracketHeight")), "hub"),
          Solids.named(beam.placed(new cadkit.modeling.Location(new cadkit.modeling.Plane(new Vector(0, 0, 60),
            new Vector(Math.cos(a), Math.sin(a), 0),
            Vector.Z()))), "arm"),
          Solids.named(Part.cylinderSpan(parameterNumber("driveRadius"), 5, parameterNumber("driveHeight"), g.centreX,
            g.centreY), "drive")
        ]);
      default:
        var path = mouthPath(), cuts:Array<Part> = [];
        for (k in 0...n) {
          var a = k * 2 * Math.PI / n, c = Math.cos(a), s = Math.sin(a), j = 0;
          for (p in path) cuts.push(Solids.named(Part.cylinderSpan(POCKET / 2, -DISC - 1, 1, c * p.x - s * p.y,
            s * p.x + c * p.y), 'pocket-$k-${j++}'));
        }
        Solids.cut(Solids.named(Part.cylinderSpan(rim, -DISC, 0), "disc"), cuts);
    };
  }
}
