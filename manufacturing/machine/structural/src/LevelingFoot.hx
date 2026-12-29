package materia.machine.structural;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Polygon;
import materia.cad.threads.ThreadSpec;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.structural.LevelingFootSpec;
import materia.machine.structural.LevelingFootSpec.LevelingFootCodec;
import materia.machine.structural.LevelingFootSpec.FootStemEnvelope;
import std.thread.Once;

/** Shared nominal foot hardware: bought foot, pad, screw, removable plate or nut.
 * Saved dimensions are layout assumptions. Supplier geometry and load qualification remain pending.
 */
class LevelingFoot extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  final spec:LevelingFootSpec;

  public static function parameters():Array<ComponentParameter> return [P.text("part",
    LevelingFootCodec.encode(Foot(100,
    20,
    materia.machine.standard.FastenerThreads.metric(20, 2.5),
    20,
    120,
    100,
    Nominal,
    NoCollar)))];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.leveling-foot",
      parameters(),
      v -> LevelingFoot(v)).numbered(v -> partNumber(LevelingFootCodec.decode(v.token("part"))))
      .procured(_ -> Buy(null, null, null)).requiring(v -> requirementsFor(LevelingFootCodec.decode(v.token("part")))));
  }

  static function requirementsFor(part:LevelingFootSpec):Array<materia.machine.component.Procurement.ProcurementRequirement> {
    final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
    return switch part {
      case Foot(d, _, thread, bottom, top, _, _, _):
        [
          req("padDiameter", "mm", null, null, d),
          req("threadDiameter", "mm", null, null, thread.majorDiameter),
          req("threadPitch", "mm", null, null, thread.pitch),
          req("stemLength", "mm", top - bottom)
        ];
      case Pad(d, h):
        [req("diameter", "mm", null, null, d), req("height", "mm", null, null, h)];
      case Screw(thread, length, _):
        [
          req("threadDiameter", "mm", null, null, thread.majorDiameter),
          req("threadPitch", "mm", null, null, thread.pitch),
          req("length", "mm", null, null, length)
        ];
      case Plate(w, d, h, bore):
        [
          req("width", "mm", null, null, w),
          req("depth", "mm", null, null, d),
          req("height", "mm", null, null, h),
          req("bore", "mm", null, null, bore)
        ];
      case Nut(profile, h, thread):
        final size = switch profile {
          case Round(d): d;
          case Hexagon(af): af;
        };
        final shape = switch profile {
          case Round(_): "round";
          case Hexagon(_): "hexagon";
        };
        [
          materia.machine.component.Procurement.ProcurementCodec.choice("profile", shape),
          req("size", "mm", null, null, size),
          req("height", "mm", null, null, h),
          req("threadDiameter", "mm", null, null, thread.majorDiameter),
          req("threadPitch", "mm", null, null, thread.pitch)
        ];
    };
  }

  static function partNumber(part:LevelingFootSpec):String return switch part {
    case Foot(d, _, thread, bottom, top, _, _, _):
      'FOOT-ASSUMED-${thread.designation}-D${Dimension.format(d)}-L${Dimension.format(top - bottom)}';
    case Pad(d, h):
      'FOOT-PAD-ASSUMED-${Dimension.format(d)}x${Dimension.format(h)}';
    case Screw(thread, length, _):
      'FOOT-SCREW-ASSUMED-${thread.designation}-L${Dimension.format(length)}';
    case Plate(w, d, h, bore):
      'FOOT-PLATE-ASSUMED-${Dimension.format(w)}x${Dimension.format(d)}x${Dimension.format(h)}-D${Dimension.format(bore)}';
    case Nut(profile, h, thread):
      final shape = switch profile {
        case Round(d): 'R${Dimension.format(d)}';
        case Hexagon(af): 'H${Dimension.format(af)}';
      };
      'FOOT-NUT-ASSUMED-${thread.designation}-${shape}x${Dimension.format(h)}';
  }

  public static function of(spec:LevelingFootSpec):LevelingFoot return LevelingFoot(ComponentValues()
    .setToken("part",
    LevelingFootCodec.encode(spec)));

  override public function fastensByForm():Bool return switch spec {
    case Nut(_, _, _), Foot(_, _, _, _, _, _, _, _): true;
    default: false;
  };

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final parsed = LevelingFootCodec.decode(v.token("part"));
    v.setToken("part", LevelingFootCodec.encode(parsed));
    super("leveling-foot", partLabel(parsed) + "; capacity unverified", "steel", parameters(), v);
    spec = parsed;
    final top = switch spec {
      case Foot(_, _, _, _, _, mount, _, _):
        mount;
      case Pad(_, height), Nut(_, height, _):
        height;
      case Screw(_, length, _):
        length;
      case Plate(_, _, height, _):
        height;
    };
    addConnector("floor", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, specIsFoot() ? top : 0));
    addConnector("frame", Mount, AssemblyFrames.axial(0, 0, top));
    final physicalTop = switch spec {
      case Foot(_, _, _, _, stemTop, _, _, _):
        stemTop;
      default:
        top;
    };
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, physicalTop));
  }

  static function partLabel(part:LevelingFootSpec):String return switch part {
    case Foot(d, _, thread, _, _, _, _, _):
      '${thread.designation} levelling foot, pad D$d';
    case Pad(d, h):
      'Levelling pad D$d x $h';
    case Screw(thread, length, _):
      '${thread.designation} levelling stud L$length';
    case Plate(w, d, h, bore):
      'Removable foot bearing plate $w x $d x $h, clearance D$bore';
    case Nut(profile, height, thread):
      final outside = switch profile {
        case Round(d):
          'round D$d';
        case Hexagon(af):
          'hexagon AF$af';
      };
      '${thread.designation} foot nut, $outside x $height';
  };

  public function specification():LevelingFootSpec return LevelingFootCodec.decode(parameterToken("part"));

  function specIsFoot():Bool return switch spec {
    case Foot(_, _, _, _, _, _, _, _):
      true;
    default:
      false;
  };

  override public function componentType():Null<ComponentType> return recipeType();

  static function radius(thread:ThreadSpec, envelope:FootStemEnvelope):Float return switch envelope {
    case Nominal:
      thread.majorDiameter / 2;
    case ThreadRoot:
      thread.externalMinorDiameter() / 2;
  };

  static function threadedCylinder(b:DocumentBuilder, radius:Float, bottom:Float, top:Float,
      thread:ThreadSpec):Feature return b.thread(b.cylinderZ(radius, bottom, top), "cyl.side", thread, AxisMinimum);

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return switch spec {
    case Foot(d, h, thread, bottom, top, _, envelope, collar):
      final pieces:Array<Feature> = [
        b.label(b.cylinderZ(d / 2, 0, h), "Pad"),
        b.label(threadedCylinder(b, radius(thread, envelope), bottom, top, thread), "Stem")
      ];
      if (collar is RoundCollar(cd, ch, z)) pieces.push(b.label(b.cylinderZ(cd / 2, z, z + ch), "Collar"));
      b.label(b.unionAll(pieces), "Foot");
    case Pad(d, h):
      b.label(b.cylinderZ(d / 2, 0, h), "Pad");
    case Screw(thread, length, envelope):
      b.label(threadedCylinder(b, radius(thread, envelope), 0, length, thread), "Stud");
    case Plate(w, d, h, bore):
      b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, 0, h), "Plate"),
        [b.cylinderZ(bore / 2, -1, h + 1)], ["Clearance hole"]), "Drilled plate");
    case Nut(profile, height, thread):
      final blank:Feature = switch profile {
        case Round(d): b.cylinderZ(d / 2, 0, height);
        case Hexagon(af): b.extrude(b.polygon(Polygon.regular(6, af)), height);
      };
      b.label(b.cutAll(b.label(blank, "Body"),
        [threadedCylinder(b, thread.majorDiameter / 2, -1, height + 1, thread.mating())], ["Thread"]), "Tapped nut");
  };
}
