package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.milling.MillDirectSpindle as D;

/** Members of the direct-drive BT30 head (`MillDirectSpindle`), all in the gauge-line frame, Z up the spindle:
 * the motor adapter on the cartridge, the disc coupling, the long drawbar through the hollow motor, the release
 * cylinder and piston on the motor's rear, and the reserved rotary-union envelope above them.
 */
class MillDirectSpindlePart extends MachineComponent {
  static var recipe:Null<ComponentType>;
  public final role:String;

  public static function roles():Array<String> return ["adapter", "coupling", "drawbar", "cylinder", "piston", "union"];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = new ComponentType("machinekit.milling.direct-spindle-part",
      [P.choice("role", roles(), "adapter")],
      v -> new MillDirectSpindlePart(v))
      .numbered(v -> "DIRECT-BT30-" + v.token("role").toUpperCase());
    return recipe;
  }

  public function new(?overrides:ComponentValues) {
    var v = P.resolve([P.choice("role", roles(), "adapter")], overrides);
    role = v.token("role");
    super("DIRECT-BT30-" + role.toUpperCase(), switch role {
      case "adapter": "Motor adapter and coupling housing — assumed interfaces";
      case "coupling": "Disc coupling with through bore — assumed";
      case "drawbar": "Drawbar through the hollow motor — assumed";
      case "cylinder": "Rear drawbar release cylinder — assumed";
      case "piston": "Release piston and rod — assumed";
      default: "Reserved rotary-union envelope for through-spindle coolant — not fitted";
    }, role == "adapter" || role == "cylinder" ? "aluminium 6061" : "steel", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
    if (role == "cylinder") addPort({
      name: "releaseAir",
      kind: Pneumatic,
      role: Consumer,
      iface: Unspecified,
      required: false
    });
    if (role == "union") addPort({name: "coolant", kind: Hydraulic, role: Passive, iface: Unspecified,
      required: false});
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  static function ring(outer:Float, inner:Float, lo:Float, hi:Float, label:String):Part
    return Solids.cut(Solids.named(Part.cylinderSpan(outer, lo, hi), '$label-outer'),
      [Solids.named(Part.cylinderSpan(inner, lo - 1, hi + 1), '$label-inner')]);

  override public function geometry(detail:ComponentDetail = Preview):Part {
    return switch role {
      case "adapter":
        var top = D.FACE - MillSpindleServo.FLANGE,
          cuts = [
            Solids.named(Part.cylinderSpan(D.COUPLING_RADIUS + 1.5, top - 1, D.FACE + 1), "coupling-bore"),
            Solids.named(Part.cylinderSpan(114.3 / 2 + 0.25, D.FACE - 4.5, D.FACE + 1), "pilot-bore")
          ];
        var i = 0;
        for (p in [[-37.5, 0.0], [37.5, 0.0], [0.0, -37.5], [0.0, 37.5]]) cuts.push(Solids.named(Part.cylinderSpan(2.75,
          Bt30Cartridge.REAR - 1, D.ADAPTER_FLANGE + 1, p[0], p[1]), 'cartridge-bolt-${i++}'));
        i = 0;
        var servoMounting = new MillSpindleServo().mounting();
        if (servoMounting == null) throw "MillSpindleServo has no mounting flange";
        for (p in servoMounting.holes) cuts.push(Solids.named(Part.cylinderSpan(5.1, top - 1,
          D.FACE + 1, p.x, p.y), 'motor-bolt-${i++}'));
        // Clamp-screw windows either side of the coupling.
        for (side in [-1, 1]) cuts.push(Solids.named(Part.box(60, 30,
          D.COUPLING_TOP - D.COUPLING_BOTTOM - 20).translated(new Vector(0, side * 50, D.COUPLING_BOTTOM + 10)),
          side < 0 ? "window-neg" : "window-pos"));
        Solids.cut(Solids.union([
          ring(55, 35, Bt30Cartridge.REAR, D.ADAPTER_FLANGE, "lower-flange"),
          ring(55, 45, D.ADAPTER_FLANGE - 1, top + 1, "collar"),
          Solids.named(Part.box(MillSpindleServo.FRAME, MillSpindleServo.FRAME,
            MillSpindleServo.FLANGE).translated(new Vector(0, 0, top)), "top-flange")
        ]), cuts);
      case "coupling":
        Solids.cut(Solids.named(Part.cylinderSpan(D.COUPLING_RADIUS, D.COUPLING_BOTTOM, D.COUPLING_TOP), "body"), [
          Solids.named(Part.cylinderSpan(6, D.COUPLING_BOTTOM - 1, D.COUPLING_TOP + 1), "through-bore"),
          Solids.named(Part.cylinderSpan(10, D.COUPLING_BOTTOM - 1, D.COUPLING_BOTTOM + 30), "lower-bore"),
          Solids.named(Part.cylinderSpan(16, D.COUPLING_TOP - 30, D.COUPLING_TOP + 1), "upper-bore")
        ]);
      case "drawbar":
        Solids.union([
          Solids.named(Part.cylinderSpan(5, 62, D.DRAWBAR_TOP), "rod"),
          Solids.named(Part.cylinderSpan(11, 222, 227), "upper-collar"),
          Solids.named(Part.cylinderSpan(7, 68, 71), "lower-collar")
        ]);
      case "cylinder":
        var b = D.CYLINDER_BOTTOM,
          top = b + MillDrawbarLayout.HEIGHT,
          w = MillDrawbarLayout.WIDTH,
          cap = MillDrawbarLayout.CAP;
        Solids.union([
          Solids.cut(Solids.named(Part.box(w, w, cap).translated(new Vector(0, 0, b)), "lower-cap"),
            [Solids.named(Part.cylinderSpan(10.5, b - 1, b + cap + 1), "rod-bore")]),
          Solids.named(Part.box(w, w, cap).translated(new Vector(0, 0, top - cap)), "upper-cap"),
          ring(MillDrawbarLayout.BORE / 2 + 5, MillDrawbarLayout.BORE / 2, b + cap, top - cap, "barrel")
        ]);
      case "piston":
        var p = D.PISTON_BOTTOM;
        Solids.union([
          ring(MillDrawbarLayout.BORE / 2 - 0.5, 10, p, p + MillDrawbarLayout.PISTON_THICKNESS, "piston"),
          Solids.named(Part.cylinderSpan(10, D.DRAWBAR_TOP + D.RELEASE_GAP, p + MillDrawbarLayout.PISTON_THICKNESS),
            "rod")
        ]);
      default:
        Solids.named(Part.cylinderSpan(25, D.CYLINDER_BOTTOM + MillDrawbarLayout.HEIGHT,
          D.CYLINDER_BOTTOM + MillDrawbarLayout.HEIGHT + 60), "union");
    };
  }
}
