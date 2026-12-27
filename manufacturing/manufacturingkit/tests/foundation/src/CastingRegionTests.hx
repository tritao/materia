import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature.CastingGeometrySolid;
import materia.casting.CastingRegion;
import materia.casting.CastingRegion.CastingRegionCodec as C;

class CastingRegionTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), "Expected " + expected + ", got " + message);
  }
  public static function run():Void {
    final a = CastingRegion.Placed({
      solid: CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(20, 30, 40)),
      pose: F.identity()
    });
    final b = CastingRegion.Placed({
      solid: CastingGeometrySolid.Cut(materia.casting.CastingSolid.Cylinder(10, 40)),
      pose: F.translation(1, 2, 3)
    });
    final one = CastingRegion.Union([a, b]);
    final two = CastingRegion.Union([b, a]);
    check(materia.project.CanonicalJson.write(C.record(one)) == materia.project.CanonicalJson.write(C.record(two)),
      "union encoding is independent of operand order");
    check(materia.project.CanonicalJson.write(C.record(CastingRegion.Intersection([a,
      b]))) == materia.project.CanonicalJson.write(C.record(CastingRegion.Intersection([
        b,
        a
      ]))),
      "intersection encoding is independent of operand order");
    final difference = CastingRegion.Difference(a, [b]);
    final restored = C.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(materia.project.CanonicalJson.write(C.record(difference))));
    check(materia.project.CanonicalJson.write(C.record(restored))
      == materia.project.CanonicalJson.write(C.record(difference)),
      "boolean expression round-trips through strict neutral records");
    final draft = CastingRegion.Drafted("former",
      materia.casting.CastingProfiles.rectangle(-20, -15, 40, 30),
      F.identity(),
      60,
      2);
    check(switch C.snapshot(C.record(draft)) {
      case Drafted(id, _, _, depth, degrees):
        id == "former" && depth == 60 && degrees == 2;
      default:
        false;
    }, "drafted expression keeps source identity, opening, depth and angle");
    rejects(() -> C.snapshot(materia.project.CanonicalJson.toJsonValue(a)), "Invalid casting text: kind");
    final raw = materia.casting.CastingRecordCodec.withField(C.record(a), "bounds", {});
    rejects(() -> C.snapshot(raw), "Unexpected casting record fields");
    rejects(() -> C.snapshot(materia.project.CanonicalJson.toJsonValue({kind: "bounds", box: {}})),
      "Unknown casting region kind");
    rejects(() -> C.snapshot(materia.project.CanonicalJson.toJsonValue({kind: "union", regions: Array<Any>()})),
      "Invalid casting region operand count");
    rejects(() -> C.copy(CastingRegion.Drafted("bad-former",
      materia.casting.CastingProfiles.roundedRectangle(-20, -15, 40, 30, 1),
      F.identity(),
      60,
      2)),
      "Casting feature bad-former");
    final children:Array<CastingRegion> = [];
    final cycle = CastingRegion.Union(children);
    children.push(cycle);
    rejects(() -> C.copy(cycle), "Casting region expression exceeds limit");
    check(switch C.copy(CastingRegion.Difference(a, [])) {
      case Difference(_, cuts):
        cuts.length == 0;
      default:
        false;
    }, "difference may have no cuts without inventing a solid");
    println("CastingRegionTests: " + assertions + " assertions passed");
  }
}
