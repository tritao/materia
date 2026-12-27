package machinekit.milling;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;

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
  public static inline final DISC:Float = 10;
  /** Pocket channel width: BT30 V-flange Ø46 plus running clearance. */
  public static inline final POCKET:Float = 47;
  /** The bracket sits above the carrier arm (60–90 above the pocket plane). */
  public static inline final BRACKET_BOTTOM:Float = 100;

  static final recipe = new machinekit.cache.Once<ComponentType>();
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
    return recipe.get(() -> new ComponentType("machinekit.milling.turret-part", parameters(),
      v -> new MillTurretPart(v))
      .numbered(v -> "TURRET-" + v.integer("pockets") + "-BT30-" + v.token("role").toUpperCase()));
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

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    return switch role {
      case "bracket":
        // Above the carrier arm, so the arm swings underneath it; the carrier hub turns in its bore.
        var top = BRACKET_BOTTOM + parameterNumber("bracketHeight");
        var body = b.unionAll([
          b.label(b.cylinderZ(60, BRACKET_BOTTOM, top), "Hub"),
          b.label(b.boxBetween(-parameterNumber("bracketReachX"), 45, -45, parameterNumber("bracketReachY"),
            BRACKET_BOTTOM, top), "Arm")
        ]);
        b.label(b.cutAll(b.label(body, "Bracket"), [b.cylinderZ(41, BRACKET_BOTTOM - 1, top + 1)], ["Pivot bore"]),
          "Bored bracket");
      case "carrier":
        // Hub on the pivot, an arm along the pivot-to-centre line above the disc, and the index drive over the centre.
        var g = geometryOf(values()), reach = Math.sqrt(g.centreX * g.centreX + g.centreY * g.centreY);
        var arm = b.label(b.boxBetween(0, reach, -30, 30, 0, 30), "Arm");
        b.label(b.unionAll([
          b.label(b.cylinderZ(40, 5, BRACKET_BOTTOM + parameterNumber("bracketHeight")), "Hub"),
          b.placeIn(arm, new Plane(new Vector(0, 0, 60), new Vector(g.centreX / reach, g.centreY / reach, 0),
            Vector.Z())),
          b.label(b.cylinderZ(parameterNumber("driveRadius"), 5, parameterNumber("driveHeight"), g.centreX, g.centreY),
            "Index drive")
        ]), "Carrier");
      default:
        var path = mouthPath(), pockets = values().integer("pockets"), cuts:Array<Feature> = [];
        for (k in 0...pockets) {
          var a = k * 2 * Math.PI / pockets, c = Math.cos(a), s = Math.sin(a);
          for (p in path) {
            cuts.push(b.label(b.cylinderZ(POCKET / 2, -DISC - 1, 1, c * p.x - s * p.y, s * p.x + c * p.y),
              'Pocket ${k + 1}'));
          }
        }
        b.label(b.cutAll(b.label(b.cylinderZ(parameterNumber("pitchRadius") + parameterNumber("rim"), -DISC, 0),
          "Disc"),
          cuts), "Pockets");
    };
  }
}
