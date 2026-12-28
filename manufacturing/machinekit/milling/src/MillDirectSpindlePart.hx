package machinekit.milling;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.milling.MillDirectSpindle as D;

/** Members of the direct-drive BT30 head (`MillDirectSpindle`), all in the gauge-line frame, Z up the spindle:
 * the motor adapter on the cartridge, the disc coupling, the long drawbar through the hollow motor, the release
 * cylinder and piston on the motor's rear, and the reserved rotary-union envelope above them.
 */
class MillDirectSpindlePart extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final role:String;

  public static function roles():Array<String> return ["adapter", "coupling", "drawbar", "cylinder", "piston", "union"];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.direct-spindle-part",
      [P.choice("role", roles(), "adapter")],
      v -> MillDirectSpindlePart(v))
      .numbered(v -> "DIRECT-BT30-" + v.token("role").toUpperCase()));
  }

  public function new(?overrides:ComponentValues) {
    final v = P.resolve([P.choice("role", roles(), "adapter")], overrides);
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
    if (role == "cylinder") {
      addPort({
        name: "releaseAir",
        kind: Pneumatic,
        role: Consumer,
        iface: Unspecified,
        required: false
      });
    }
    if (role == "union") {
      addPort({name: "coolant", kind: Hydraulic, role: Passive, iface: Unspecified,
        required: false});
    }
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  /** A tube on the spindle axis. */
  static function ring(b:DocumentBuilder, outer:Float, inner:Float, lo:Float, hi:Float, label:String):Feature
    return b.label(b.cutAll(b.cylinderZ(outer, lo, hi), [b.cylinderZ(inner, lo - 1, hi + 1)]), label);

  static function slab(b:DocumentBuilder, width:Float, lo:Float, hi:Float, label:String):Feature
    return b.label(b.boxBetween(-width / 2, width / 2, -width / 2, width / 2, lo, hi), label);

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    return switch role {
      case "adapter":
        final top = D.FACE - MillSpindleServo.FLANGE;
        final cuts:Array<Feature> = [
          b.label(b.cylinderZ(D.COUPLING_RADIUS + 1.5, top - 1, D.FACE + 1), "Coupling bore"),
          b.label(b.cylinderZ(114.3 / 2 + 0.25, D.FACE - 4.5, D.FACE + 1), "Motor pilot")
        ];
        for (k => p in [[-37.5, 0.0], [37.5, 0.0], [0.0, -37.5], [0.0, 37.5]]) {
          cuts.push(b.label(b.cylinderZ(2.75, Bt30Cartridge.REAR - 1, D.ADAPTER_FLANGE + 1, p[0], p[1]),
            'Cartridge bolt ${k + 1}'));
        }
        final servoMounting = MillSpindleServo().mounting();
        if (servoMounting == null) throw "MillSpindleServo has no mounting flange";
        for (k => p in servoMounting.holes)
          cuts.push(b.label(b.cylinderZ(5.1, top - 1, D.FACE + 1, p.x, p.y), 'Motor bolt ${k + 1}'));
        // Clamp-screw windows either side of the coupling.
        for (side in [-1, 1]) {
          cuts.push(b.label(b.boxBetween(-30, 30, side * 50 - 15, side * 50 + 15,
            D.COUPLING_BOTTOM + 10, D.COUPLING_TOP - 10), side < 0 ? "Front window" : "Rear window"));
        }
        final housing = b.unionAll([
          ring(b, 55, 35, Bt30Cartridge.REAR, D.ADAPTER_FLANGE, "Cartridge flange"),
          ring(b, 55, 45, D.ADAPTER_FLANGE - 1, top + 1, "Collar"),
          slab(b, MillSpindleServo.FRAME, top, D.FACE, "Motor flange")
        ]);
        b.label(b.cutAll(b.label(housing, "Housing"), cuts), "Bores, bolts and windows");
      case "coupling":
        b.label(b.cutAll(b.label(b.cylinderZ(D.COUPLING_RADIUS, D.COUPLING_BOTTOM, D.COUPLING_TOP), "Body"), [
          b.cylinderZ(6, D.COUPLING_BOTTOM - 1, D.COUPLING_TOP + 1),
          b.cylinderZ(10, D.COUPLING_BOTTOM - 1, D.COUPLING_BOTTOM + 30),
          b.cylinderZ(16, D.COUPLING_TOP - 30, D.COUPLING_TOP + 1)
        ], [
          "Drawbar passage",
          "Spindle bore",
          "Motor bore"
        ]), "Bored coupling");
      case "drawbar":
        b.label(b.unionAll([
          b.label(b.cylinderZ(5, 62, D.DRAWBAR_TOP), "Rod"),
          b.label(b.cylinderZ(11, 222, 227), "Spring collar"),
          b.label(b.cylinderZ(7, 68, 71), "Gripper collar")
        ]), "Drawbar");
      case "cylinder":
        final bottom = D.CYLINDER_BOTTOM;
        final top = bottom + MillDrawbarLayout.HEIGHT;
        final width = MillDrawbarLayout.WIDTH;
        final cap = MillDrawbarLayout.CAP;
        b.label(b.unionAll([
          b.label(b.cutAll(slab(b, width, bottom, bottom + cap, "Lower cap"),
            [b.cylinderZ(10.5, bottom - 1, bottom + cap + 1)], ["Rod bore"]), "Bored lower cap"),
          slab(b, width, top - cap, top, "Upper cap"),
          ring(b, MillDrawbarLayout.BORE / 2 + 5, MillDrawbarLayout.BORE / 2, bottom + cap, top - cap, "Barrel")
        ]), "Release cylinder");
      case "piston":
        final bottom = D.PISTON_BOTTOM;
        final top = bottom + MillDrawbarLayout.PISTON_THICKNESS;
        b.label(b.unionAll([
          ring(b, MillDrawbarLayout.BORE / 2 - 0.5, 10, bottom, top, "Piston"),
          b.label(b.cylinderZ(10, D.DRAWBAR_TOP + D.RELEASE_GAP, top), "Rod")
        ]), "Piston and rod");
      default:
        final bottom = D.CYLINDER_BOTTOM + MillDrawbarLayout.HEIGHT;
        b.label(b.cylinderZ(25, bottom, bottom + 60), "Rotary-union envelope");
    };
  }
}
