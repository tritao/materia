package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.Solids;
import std.thread.Once;

/** Reviewed solid groups from pinned supplier STEP. Coordinates: X closes jaws, Y across jaws, Z up. */
class ZppComponent extends MachineComponent {
  static final recipe = Once<ComponentType>();
  /** Supplier STEP imports by model, read once per file. */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final sources = materia.machine.cache.Memos.shapes("zpp-step-imports", 8);
  /** A role's solids, unplaced, by model and role: a role's members are drawn many times, each from its own copy. */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final groups = materia.machine.cache.Memos.parts("zpp-role-solids", 32);
  public static inline final VISE_BOTTOM:Float = 23.3172156163821;
  public static inline final BED:Float = VISE_BOTTOM + 11.684;
  public static inline final RAW_GAP:Float = 59;
  public static function roles():Array<String> return [
    "body",
    "positive-jaw",
    "negative-jaw",
    "screw",
    "plate",
    "stud",
    "stud-link",
    "ar-body",
    "ar-positive-carrier",
    "ar-negative-carrier",
    "ar-positive-soft-jaw",
    "ar-negative-soft-jaw",
    "ar-positive-hard-jaw",
    "ar-negative-hard-jaw",
    "plate96",
    "stud96",
    "stud-link96"
  ];
  public function new(public final role:String = "body") {
    if (!roles().contains(role)) throw "Unknown ZPP workholding member";
    final suffix = if (isLink())(role == "stud-link96" ? "NOMINAL-M10x20" : "NOMINAL-M8x16") else {
      final digest = hash(model());
      digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(12));
    };
    super("ZPP-" + (if (isLink())(if (role == "stud-link96") "TS96-M10-LINK" else "TS52-M8-LINK") else model()) + "-"
      + role + "-" + suffix,
      isLink() ? "Nominal threaded pull-stud connection envelope" : "ZPP " + model() + " supplier STEP: " + role,
      (role == "ar-body" || role.contains("soft-jaw")) ? "aluminium 6061" : "steel");
    addConnector("mount", Mount, F.axial(0, 0, 0));
    if (role == "ar-body") {
      for (i in 0...2) {
        final name = i == 0 ? "airA" : "airB";
        addConnector(name, Face, F.alongY(77.5, i == 0 ? -11 : 11, 10, 1, 0, 0));
        addPort({name: name, kind: Pneumatic, role: Consumer, iface: Unspecified, required: false, connector: name});
      }
    }

  }
  public static function directory():String return materia.machine.catalog.SupplierLibraries.zpp();
  public static function hash(model:String):String return switch model {
    case "CV15075":
      "b782addb56e6a6ef7ba42cc0b92b436095a9446adee44c76b5f46b7c3030ce6a";
    case "TS52-108":
      "7a1b4c016ef48c9a031434050236be9584657259652eddd20f07fd5530876f76";
    case "ps16f":
      "7fdc724d4de71ff3437a6a49cd03e7bd3c14928151a2579cf8561de955a4a7e9";
    case "AR155_I":
      "69bf1c9add67720c3ad1b2c744bc6be97f38cefabe2518e4c475645055c96e84";
    case "TS96-155":
      "2af3087bdd43a449d84976074027fef8f3661ba2bbd59a27003dc5b0028ef1ec";
    case "ps20f":
      "0220bb52a9811a081a0768ae03d8bb52ae783ea03130ff9f20264c3352b66b75";
    default:
      throw "Unknown ZPP CAD model";
  };
  function isLink():Bool return role == "stud-link" || role == "stud-link96";
  function model():String return if (role == "plate96") "TS96-155" else if (role == "stud96") "ps20f"
    else if (role.startsWith("ar-")) "AR155_I" else if (role == "plate") "TS52-108" else if (role == "stud") "ps16f"
    else "CV15075";
  static function source(model:String):Shape return sources.get(model, () -> {
    final path = directory() + "/" + model + ".stp";
    if (!std.fs.Files.metadata(path).isOk()) throw "Missing ZPP CAD; run python3 tools/suppliers/zppcnc.py --prepare";
    if (materia.machine.catalog.PinnedCad.sha256(path) != hash(model)) throw "Unreviewed ZPP STEP: " + model;
    return materia.machine.cache.Parallel.serialized(() -> Shape.importStep(path));
  });
  override public function hasGeometry():Bool return true;
  /** The supplier's solids as its STEP ships them; the stud links are nominal envelopes. */
  override public function geometryFidelity():materia.machine.component.GeometryFidelity return isLink()
    ? super.geometryFidelity() : materia.machine.component.GeometryFidelity.Supplier;
  /** A stud link's nominal envelope; the supplier members are solids of a pinned STEP file (`geometry`). */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (!isLink()) return null;
    final wide = role == "stud-link96";
    final half = wide ? 10 : 8;
    return b.label(b.cylinderZ(wide ? 5 : 4, -half, half), "Stud link");
  }
  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (isLink()) return super.geometry(detail);
    final group = groups.get(model() + "|" + role, () -> solids());
    final pose = if (role == "stud" || role == "stud96") F.fromRotationMatrix(0,
      0,
      (if (role == "stud") -24.638 else -29.083),
      [0, 0, 1, 0, -1, 0, 1, 0, 0]) else if (role.startsWith("ar-")) F.fromRotationMatrix(0,
      0,
      0,
      [1, 0, 0, 0, 0, -1, 0, 1, 0]) else F.fromRotationMatrix(0,
      0,
      (if (role == "plate" || role == "plate96") 0 else VISE_BOTTOM),
      [0, 0, 1, 1, 0, 0, 0, 1, 0]);
    defer group.close();
    final result = materia.machine.assembly.PosedParts.moved(group, pose);
    return detail == Envelope ? Solids.envelope(result) : result;
  }

  /** This member's solids taken from the supplier STEP, as it places them. */
  function solids():Part {
    final raw = source(model());
    final indices:Array<Int> = switch role {
      case "body":
        [for (i in 0...81) i].concat([83]);
      case "positive-jaw":
        [81, 85, 86, 89, 91, 92, 93, 94];
      case "negative-jaw":
        [82, 87, 88, 90, 95, 96, 97, 98];
      case "screw":
        [84];
      case "plate":
        [0]; // remove shipping dust covers to expose installed mounting screws
      case "stud", "plate96", "stud96", "ar-body":
        [0];
      case "ar-positive-carrier":
        [1];
      case "ar-negative-carrier":
        [2];
      case "ar-positive-soft-jaw":
        [3];
      case "ar-negative-soft-jaw":
        [4];
      case "ar-positive-hard-jaw":
        [5];
      case "ar-negative-hard-jaw":
        [6];
      default:
        throw "Unknown ZPP member";
    };
    final expected = if (role.startsWith("ar-")) 7 else if (role == "plate96" || role == "stud96"
      || role == "stud") 1 else if (role
      == "plate") 5 else 99;
    final pieces:Array<Shape> = [];
    defer {
      for (p in pieces) p.close();
      raw.close();
    }
    if (raw.subshapeCount(CadKit.ShapeKind.Solid) != expected) throw "ZPP solid layout changed";
    for (i in indices) pieces.push(raw.subshape(CadKit.ShapeKind.Solid, i));
    final group = Part(Shape.compound(pieces));
    return group;
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.zpp-supplier-member",
      [P.choice("role", roles(), "body")],
      v -> ZppComponent(v.token("role")),
      true, {materialEditable: false}).numbered(v -> {
        final member = v.token("role");
        final product = if (member == "plate96") "TS96-155" else if (member == "stud96") "PS20F"
          else if (member == "stud-link96") "TS96-M10-LINK" else if (member == "stud-link") "TS52-M8-LINK"
          else if (member.startsWith("ar-")) "AR155-I" else if (member == "plate") "TS52-108" else if (member == "stud")
          "PS16F" else "CV15075";
        return 'ZPP-$product-${member.toUpperCase()}';
      }).procured(_ -> Buy(null, null, null)));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("role", role);
}
