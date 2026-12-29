package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** One member of a bought 4th axis (`MillIndexerSpec`): the stationary body, the rotating faceplate, the tailstock or
 * the work chuck. Envelopes only; no worm, brake or bearing construction is invented.
 *
 * Frames, A along +X:
 * - body: origin on the mounting face below the faceplate's front face;
 * - faceplate: origin on A at its front face;
 * - tailstock: origin on its mounting face below the centre point, which points -X;
 * - chuck: origin on A at its back face, front face towards +X;
 * - jaw: origin on its grip face at the chuck's front face, opening along +Z.
 */
class MillIndexerPart extends MachineComponent {
  public static inline final JAW_LENGTH:Float = 25;
  /** Centre point and quill ahead of the tailstock body. */
  public static inline final QUILL_REACH:Float = 40;

  static final recipe = Once<ComponentType>();
  public final role:String;
  public final spec:MillIndexerSpec;

  /** Air channels the rotary's union carries to the chuck. */
  public static function unionChannels():Array<String> return ["clampAir", "releaseAir", "seatSense", "blowOff"];

  public static function roles():Array<String> return ["body", "faceplate", "tailstock", "chuck", "jaw"];

  /** `grip` is the jaw face's clamped radius from A (jaw role only). */
  public static function parameters():Array<ComponentParameter>
    return MillIndexerSpec.parameters().concat([P.choice("role", roles(), "body"), P.length("grip", 45)]);

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.indexer-part", parameters(),
      v -> MillIndexerPart(v))
      .numbered(v -> switch v.token("role") {
        case "body": "INDEXER-180-CLASS";
        case "faceplate": "INDEXER-180-CLASS-FACEPLATE";
        case "tailstock": "INDEXER-180-CLASS-TAILSTOCK";
        case "chuck": 'INDEXER-CHUCK-${Dimension.format(v.number("chuckDiameter"))}-4JAW';
        default: 'INDEXER-CHUCK-${Dimension.format(v.number("chuckDiameter"))}-JAW-${Dimension.format(v.number("grip"))}';
      }));
  }

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    role = v.token("role");
    spec = MillIndexerSpec(v);
    final h = spec.number("centreHeight");
    super(switch role {
      case "body": "INDEXER-180-CLASS";
      case "faceplate": "INDEXER-180-CLASS-FACEPLATE";
      case "tailstock": "INDEXER-180-CLASS-TAILSTOCK";
      case "chuck": "INDEXER-CHUCK-" + spec.number("chuckDiameter") + "-4-JAW-PNEUMATIC";
      default: "INDEXER-CHUCK-" + spec.number("chuckDiameter") + "-JAW-" + v.number("grip");
    }, switch role {
      case "body": "Bought 180-class NC rotary with brake: catalogue-class envelope";
      case "faceplate": "Faceplate included in the bought rotary";
      case "tailstock": "Manual tailstock matched to the rotary centre height";
      case "chuck": "Pneumatic 4-jaw self-centring chuck on an adapter plate, fed through the rotary union";
      default: "Chuck jaw, ground to the setup's grip";
    }, role == "chuck" || role == "faceplate" || role == "jaw" ? "steel" : "cast iron", false, v);
    switch role {
      case "body":
        addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
        addConnector("rotation", Axis, F.alongY(-spec.number("faceThickness"), 0, h, 1, 0, 0));
        final length = spec.number("bodyLength");
        final width = spec.number("bodyWidth") + spec.number("motorWidth");
        final mass = spec.number("mass") - spec.number("rotatingMass");
        declareMass(mass, Vector(-spec.number("faceThickness") - length / 2, -spec.number("motorWidth") / 2, h / 2),
          boxInertia(mass, length, width, spec.bodyTop()));
        // Optional until the mill models its air and electrical services (DRILL_TAP_PLAN.md DT8).
        addPort({name: "brakeAir", kind: Pneumatic, role: Consumer, iface: Unspecified, required: false});
        addPort({name: "brakeRelease", kind: Signal, role: Consumer, iface: Unspecified, required: false});
        addPort({name: "brakeReleased", kind: Signal, role: Supply, iface: Unspecified, required: false});
        addPort({name: "motorPower", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
        addPort({name: "encoder", kind: Signal, role: Supply, iface: Unspecified, required: false});
        for (channel in unionChannels())
          addPort({name: "union-" + channel, kind: Pneumatic, role: Passive, iface: Unspecified, required: false});
      case "faceplate":
        addConnector("axis", Axis, F.alongY(-spec.number("faceThickness"), 0, 0, 1, 0, 0));
        addConnector("work", Mount, F.alongY(0, 0, 0, 1, 0, 0));
        final m = spec.number("rotatingMass");
        final r = spec.number("faceDiameter") / 2;
        final t = spec.number("faceThickness");
        declareMass(m, Vector(-t / 2, 0, 0), InertiaTensor(m * r * r / 2, 0, 0, m * (3 * r * r + t * t) / 12, 0,
          m * (3 * r * r + t * t) / 12));
      case "tailstock":
        addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
        addConnector("centre", Axis, F.alongY(0, 0, h, -1, 0, 0));
        final m = spec.number("tailstockMass");
        final length = spec.number("tailstockLength");
        declareMass(m, Vector(QUILL_REACH + length / 2, 0, h / 2),
          boxInertia(m, length, spec.number("tailstockWidth"), h));
      case "chuck":
        addConnector("seat", Mount, F.alongY(0, 0, 0, 1, 0, 0));
        addConnector("work", Mount, F.alongY(spec.number("chuckLength"), 0, 0, 1, 0, 0));
        final m = spec.number("chuckMass");
        final r = spec.number("chuckDiameter") / 2;
        final l = spec.number("chuckLength");
        declareMass(m, Vector(l / 2, 0, 0), InertiaTensor(m * r * r / 2, 0, 0, m * (3 * r * r + l * l) / 12, 0,
          m * (3 * r * r + l * l) / 12));
        // Clamp and release pistons, an air-gauge seat check on the jaw faces and a face blow-off.
        for (channel in unionChannels())
          addPort({name: channel, kind: Pneumatic, role: Consumer, iface: Unspecified, required: false});
      default:
        addConnector("guide", Mount, F.identity());
        declareMass(spec.number("jawMass"), Vector(JAW_LENGTH / 2, 0, jawSpan(v.number("grip")) / 2));
    }
  }

  /** Radial jaw height from the grip face to just inside the chuck body's rim. */
  function jawSpan(grip:Float):Float {
    final span = spec.number("chuckDiameter") / 2 - 10 - grip;
    if (!(span > 10)) throw "Jaw grip leaves no jaw inside the chuck";
    return span;
  }

  static function boxInertia(m:Float, x:Float, y:Float, z:Float):InertiaTensor
    return InertiaTensor(m * (y * y + z * z) / 12, 0, 0, m * (x * x + z * z) / 12, 0, m * (x * x + y * y) / 12);

  override public function componentType():Null<ComponentType> return recipeType();

  /** The body carries the rotary's servo, which drives A through the worm (`MillIndexer`'s "worm" gearbox). */
  override public function motorDrive():Null<materia.machine.motion.MotorDrive>
    return role == "body" ? servo() : null;

  var servoMotor:Null<materia.machine.motion.ServoMotor>;

  /** The generic catalogue servo of the spec's power, standing for the unpublished vendor motor. */
  public function servo():materia.machine.motion.ServoMotor {
    if (servoMotor == null) {
      servoMotor =
        materia.machine.motion.ServoMotor.model('GENERIC-SERVO-${spec.number("servoPower").toInt()}W');
    }
    return servoMotor;
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final h = spec.number("centreHeight");
    final bore = spec.number("bore") / 2;
    /** A cylinder about A at height `z`, from x0 to x1. */
    function about(radius:Float, z:Float, x0:Float, x1:Float):Feature
      return b.cylinderAlong(Vector(0, 0, z), Vector.X(), radius, x0, x1);
    return switch role {
      case "body":
        final front = -spec.number("faceThickness");
        final back = front - spec.number("bodyLength");
        final side = spec.number("bodyWidth") / 2;
        final envelope = b.unionAll([
          b.label(b.boxBetween(back, front, -side, side, 0, h), "Pedestal"),
          b.label(about(spec.number("housingRadius"), h, back, front), "Housing"),
          b.label(b.boxBetween(back, front, -side - spec.number("motorWidth"), -side, 0, spec.number("motorHeight")),
            "Motor box")
        ]);
        b.label(b.cutAll(b.label(envelope, "Rotary body"), [about(bore, h, back - 1, front + 1)], ["Bore"]),
          "Bored body");
      case "faceplate":
        final back = -spec.number("faceThickness");
        b.label(b.cutAll(b.label(about(spec.number("faceDiameter") / 2, 0, back, 0), "Faceplate"),
          [about(bore, 0, back - 1, 1)], ["Bore"]), "Bored faceplate");
      case "tailstock":
        final back = QUILL_REACH + spec.number("tailstockLength");
        final side = spec.number("tailstockWidth") / 2;
        b.label(b.unionAll([
          b.label(b.boxBetween(QUILL_REACH, back, -side, side, 0, h), "Body"),
          b.label(about(side - 10, h, QUILL_REACH, back), "Barrel"),
          b.label(about(spec.number("quillDiameter") / 2, h, 10, QUILL_REACH), "Quill"),
          b.label(about(5, h, 0, 10), "Centre")
        ]), "Tailstock");
      case "chuck":
        final front = spec.number("chuckLength") - JAW_LENGTH;
        b.label(b.cutAll(b.label(about(spec.number("chuckDiameter") / 2, 0, 0, front), "Chuck"),
          [about(bore, 0, -1, front + 1)], ["Bore"]), "Bored chuck");
      default:
        b.label(b.boxBetween(0, JAW_LENGTH, -12, 12, 0, jawSpan(parameterNumber("grip"))), "Jaw");
    }
  }
}
