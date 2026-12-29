package materia.machine.extrusion;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ProcurementIntent;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.text.StringBuilder;

typedef SupplierHardwareSource = {
  var id:String;
  var sha256:String;
  var cadUrl:String;
  var cacheName:String;
  var kind:String;
  var profile:String;
  var description:String;
  /** The maker's article number. */
  var article:String;
  var notice:String;
}

/** A user-supplied, checksum-pinned nominal supplier solid in its original CAD frame.
 * No original STEP data is bundled. Source mating frames are independent of the generic geometry.
 */
class SupplierHardware extends ExtrusionAccessory {
  public final productId:String;
  public final stepText:String;
  public static inline final BRACKET = "motedis:732";
  public static inline final SHA256 = "c3020c4395d235707ed16d4b2d232a699621daaeb112f10cb4839ba4859a26be";
  public static inline final CAD_URL = "https://www.motedis.com/shop/products_files/Motedis_S5IBR2020_1.zip";
  public static inline final DRAWING_URL = "https://www.motedis.com/shop/products_files/Motedis_S5IBR2020-Drawing.pdf";

  public static inline final NUT = "motedis:4225";
  public static inline final CAP20 = "motedis:155";
  public static inline final CAP2040 = "motedis:568";

  public static function ids():Array<String> return [BRACKET, NUT, CAP20, CAP2040];
  public static function supports(id:String):Bool return ids().contains(id);

  public static function info(id:String):SupplierHardwareSource {
    var description:String;
    var article:String;
    var sha:String;
    var url:String;
    var cache:String;
    var kind:String;
    var profile = "";
    var notice:String;
    switch id {
      case BRACKET:
        description = "Motedis bracket 20x20 I-type slot 5 (S5IBR2020)";
        article = "S5IBR2020";
        sha = SHA256;
        url = CAD_URL;
        cache = "bracket-I5-20";
        kind = "bracket";
        notice = "Nominal locating-lug overlap 0.0211 mm³";
      case NUT:
        description = "Motedis guided spring-ball slot nut I5 M4 (S5ISMONM4G)";
        article = "S5ISMONM4G";
        sha = "ab7969a637dfef5e0a44a60cd9af8b4e5a8fe82505e45daac593d174f2da7507";
        url = "https://www.motedis.com/shop/products_files/Motedis_S5ISMONM4G_1.zip";
        cache = "nut-I5-M4";
        kind = "nut";
        notice = "Nominal seated nut; undeformed spring ball; M4 thread represented by its pilot bore";
      case CAP20:
        description = "Motedis cover cap 20 I-type slot 5 (PTS5I20x20)";
        article = "PTS5I20x20";
        sha = "c75f10b74a917a88a11e2bda67abd8a0f501de5e76b118e00ef45cfd2130b040";
        url = "https://www.motedis.com/shop/products_files/Motedis_PTS5I20x20.zip";
        cache = "cap-I5-20";
        kind = "cap";
        profile = "MOTEDIS-20x20-I5";
        notice = "Undeformed nominal press-fit pin and locating tab; 5 mm insertion";
      case CAP2040:
        description = "Motedis cover cap 20x40 I-type slot 5 (PTS5I20x40)";
        article = "PTS5I20x40";
        sha = "d3670a0edc0efe4d7c638ad927d05d28b0224c1405b6a4921daf53bf5a85a312";
        url = "https://www.motedis.com/shop/products_files/Motedis_PTS5I20x40.zip";
        cache = "cap-I5-2040";
        kind = "cap";
        profile = "MOTEDIS-20x40-I5";
        notice = "Undeformed nominal press-fit pins and locating tab; 6 mm insertion";
      default:
        throw "No verified supplier hardware interface: " + id;
    }
    return {
      id: id,
      sha256: sha,
      cadUrl: url,
      cacheName: cache,
      kind: kind,
      profile: profile,
      description: description,
      article: article,
      notice: notice
    };
  }

  static function sha256Text(text:String):String {
    final digest = Sha256.digest(Bytes.ofString(text));
    final hex = StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    return hex.toString();
  }

  public static function verify(id:String, text:String):Void {
    if (!supports(id)) throw "No verified mounting interface for this supplier product";
    if (sha256Text(text) != info(id).sha256)
      throw "Supplier STEP does not match the pinned product CAD; import as an unverified STEP instead";
  }

  public function new(id:String, text:String) {
    verify(id, text);
    final source = info(id);
    super(source.kind, "I5", source.kind == "cap" ? "" : "M4", 1, source.profile, nominalSpec(id));
    productId = id;
    stepText = text;
    addFacet(ProcurementIntent(Buy("Motedis", source.article, null)));
  }

  static function nominalSpec(id:String):materia.machine.extrusion.ExtrusionAccessory.ExtrusionAccessoryNominal {
    final source = info(id);
    var mount = AssemblyFrames.identity();
    var cross = AssemblyFrames.identity();
    var seat = AssemblyFrames.identity();
    var crossSeat = AssemblyFrames.identity();
    var wall:Float = 0;
    var minimum:Float = 0;
    var maximum:Float = 0;
    var penetration:Float = 0;
    switch id {
      case BRACKET:
        mount = mountFrame();
        cross = crossFrame();
        seat = AssemblyFrames.fromRotationMatrix(-3, 10.5, 0, [0, -1, 0, 0, 0, 1, -1, 0, 0]);
        crossSeat = AssemblyFrames.fromRotationMatrix(-10.5, 3, 0, [0, 0, -1, 0, 1, 0, 1, 0, 0]);
        wall = 3;
        minimum = -12.970475;
        maximum = 7.500001;
      case NUT:
        // Source shoulder is z=-0.6; translated top at -1.2 seats it against the profile's 1.8 mm lip.
        mount = AssemblyFrames.fromRotationMatrix(0, 0, 1.2, [0, 0, 1, 1, 0, 0, 0, 1, 0]);
        wall = 4.6;
        minimum = -3.000001;
        maximum = 9.000001;
      case CAP20 | CAP2040:
        // The outer rim seats at source z=2.5; the rectangular source is centered at x=10 and rotated 90°.
        final normalizedToSource = id == CAP20
          ? AssemblyFrames.translation(0, 0, 2.5)
          : AssemblyFrames.fromRotationMatrix(10, 0, 2.5, [0, 1, 0, -1, 0, 0, 0, 0, 1]);
        mount = AssemblyFrames.compose(normalizedToSource, AssemblyFrames.axial(0, 0, 0));
        wall = 2.5;
        penetration = id == CAP20 ? 5 : 6;
      default:
        throw "Unsupported supplier hardware";
    }
    return {
      designation: id,
      description: source.description,
      mount: mount,
      crossMount: cross,
      screwSeat: seat,
      crossScrewSeat: crossSeat,
      wall: wall,
      minimum: minimum,
      maximum: maximum,
      penetration: penetration
    };
  }

  /** Source +X is toward the profile, +Y runs along the slot, +Z spans bracket width. */
  public static function mountFrame():AssemblyFrame return AssemblyFrames.fromRotationMatrix(0, 10.5, 0,
    [0, -1, 0, 0, 0, 1, -1, 0, 0]);

  public static function crossFrame():AssemblyFrame return AssemblyFrames.fromRotationMatrix(-10.5, 0, 0,
    [0, 0, -1, 0, 1, 0, 1, 0, 0]);

  /** The maker's solid is this part's geometry: it does not record the generic shape it is an `ExtrusionAccessory` for. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return null;

  override public function geometry(detail:ComponentDetail =
    Preview):Part return Part(Shape.importStepText(stepText));
  override public function componentType():Null<ComponentType> return null;
  override public function values():ComponentValues return ComponentValues()
    .setToken("supplier", productId)
    .setToken("sha256", info(productId).sha256)
    .setToken("material", materialSpec());
}
