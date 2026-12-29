import CadKit;
import materia.cad.ElementNames;
import materia.cad.Shape;

/** Topological names seen from Haxe (plans/TOPOLOGICAL_NAMING.md, TN1): the core's names cross the ABI intact. */
class NamingSmoke {
  public static function run():Void {
    check(Shape.namingScheme() == 2, "naming scheme 2");
    final box = Shape.box(10, 20, 30);
    final faces = box.elementNames(CadKit.ShapeKind.Face);
    check(faces.length == 6 && faces.contains("box.+z"), "box faces are named by role: " + faces.join(","));
    check(box.elementNames(CadKit.ShapeKind.Edge).contains("E(box.+x|box.+z)"),
      "box edges are named by their faces");
    final stamped = box.stamped("f3", []);
    check(stamped.elementNames(CadKit.ShapeKind.Face).contains("f3:box.+z"), "stamping tags new names");
    final moved = stamped.translate(materia.cad.Geometry.vec3(1, 2, 3));
    final again = moved.stamped("f4", [stamped]);
    check(again.elementNames(CadKit.ShapeKind.Face).join(",") == stamped.elementNames(CadKit.ShapeKind.Face).join(","),
      "names carried through a move are not stamped again");
    final line = Shape.fromOwnedHandle(CadKit.lineChecked(materia.cad.Geometry.vec3(0, 0, 0),
      materia.cad.Geometry.vec3(1, 0, 0)));
    final named = line.withElementNames(CadKit.ShapeKind.Edge, ["rectangle edge"]);
    check(named.elementName(CadKit.ShapeKind.Edge, 0) == "rectangle%20edge", "seeded ids are escaped");
    // Face descriptors (what an editor without the B-rep matches mates on) carry the names.
    final descriptors = materia.cad.parametric.GeometricConnectors.describeFaces(stamped);
    check(descriptors.contains('"name":"f3:box.+z"'), "face descriptors carry names");
    checkSolidsAliasesLabels();
    checkDeleted();
    checkScheme();
    for (shape in [named, line, again, moved, stamped, box]) shape.close();
  }

  /** Bodies are named, a merged face is found by any of its names, and names read as words (TN9). */
  static function checkSolidsAliasesLabels():Void {
    final a = Shape.box(10, 20, 30).stamped("a", []);
    final b = Shape.box(10, 20, 30).stamped("b", []);
    final fused = a.fuse(b);
    check(fused.elementNames(CadKit.ShapeKind.Solid).join(",") == "a:solid",
      "the fused body keeps a's name: " + fused.elementNames(CadKit.ShapeKind.Solid).join(",")
      + " / " + fused.elementAliases(CadKit.ShapeKind.Solid).join(","));
    final top = fused.elementNames(CadKit.ShapeKind.Face).indexOf("a:box.+z");
    check(top >= 0 && fused.elementAliases(CadKit.ShapeKind.Face)[top].contains("b:box.+z"),
      "b's name is an alias");
    final wanted = materia.cad.parametric.TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Face,
      surfaceKind: CadKit.SurfaceKind.Plane,
      curveKind: CadKit.CurveKind.Unknown,
      x: 1e6,
      y: 1e6,
      z: 1e6,
      dx: 0,
      dy: 0,
      dz: 1,
      measure: 1,
      midpoint: true,
      name: "b:box.+z"
    });
    final found = materia.cad.parametric.TopologyResolver.resolve(fused, wanted, CadKit.ShapeKind.Face);
    check(found.index == top && found.method == materia.cad.parametric.TopologyResolution.ResolutionMethod.Name,
      "a reference to b's top finds the merged face by its alias");
    check(ElementNames.label("f7:fillet(E(f3:box.+x|f3:box.+z))")
      == "f7 \u203A fillet of f3 \u203A edge between right and top",
      "names read as words: " + ElementNames.label("f7:fillet(E(f3:box.+x|f3:box.+z))"));
    for (shape in [fused, b, a]) shape.close();
  }

  /** A reference whose name was made by a feature the document no longer has is `Deleted`, not merely lost. */
  static function checkDeleted():Void {
    final document = materia.cad.parametric.Document();
    final box = document.add(materia.cad.parametric.features.BlockFeature.corner(10, 20, 30));
    final fillet = document.add(materia.cad.parametric.features.FilletFeature(box, 1));
    document.recompute();
    final gone = materia.cad.parametric.TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Face,
      surfaceKind: CadKit.SurfaceKind.Plane,
      curveKind: CadKit.CurveKind.Unknown,
      x: 1e6,
      y: 1e6,
      z: 1e6,
      dx: 0,
      dy: 0,
      dz: 1,
      measure: 1,
      midpoint: true,
      name: "f99:box.+z"
    });
    final reference = materia.cad.parametric.TopologyReference.fromFingerprint(fillet, CadKit.ShapeKind.Face, gone,
      box);
    check(reference.remap() == materia.cad.parametric.ReferenceState.Deleted,
      "a reference made by a missing feature is Deleted");
    final lost = materia.cad.parametric.TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Face,
      surfaceKind: CadKit.SurfaceKind.Plane,
      curveKind: CadKit.CurveKind.Unknown,
      x: 1e6,
      y: 1e6,
      z: 1e6,
      dx: 0,
      dy: 0,
      dz: 1,
      measure: 1,
      midpoint: true,
      name: "f1:box.+w"
    });
    final other = materia.cad.parametric.TopologyReference.fromFingerprint(fillet, CadKit.ShapeKind.Face, lost, box);
    check(other.remap() == materia.cad.parametric.ReferenceState.Unresolved,
      "a lost element of an existing feature is Unresolved");
    document.close();
  }

  /** A stored name from other naming rules is dropped on load (TN-D13); one from today's rules is kept. */
  static function checkScheme():Void {
    final baseFields = [
      std.json.JsonField("surface", std.json.JsonValue.Text("plane")),
      std.json.JsonField("curve", std.json.JsonValue.Text("unknown")),
      std.json.JsonField("x", std.json.JsonValue.Number(0)),
      std.json.JsonField("y", std.json.JsonValue.Number(0)),
      std.json.JsonField("z", std.json.JsonValue.Number(0)),
      std.json.JsonField("dx", std.json.JsonValue.Number(0)),
      std.json.JsonField("dy", std.json.JsonValue.Number(0)),
      std.json.JsonField("dz", std.json.JsonValue.Number(1)),
      std.json.JsonField("measure", std.json.JsonValue.Number(1)),
      std.json.JsonField("name", std.json.JsonValue.Text("f1:box.+z"))
    ];
    final currentRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields.concat([
      std.json.JsonField("naming", std.json.JsonValue.Integer(std.Int64.ofInt(Shape.namingScheme())))
    ])));
    check(materia.cad.parametric.DocumentCodec.decodeFingerprint(currentRecord,
      CadKit.ShapeKind.Face).name == "f1:box.+z",
      "current names load");
    final otherRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields.concat([
      std.json.JsonField("naming", std.json.JsonValue.Integer(std.Int64.ofInt(Shape.namingScheme() + 1)))
    ])));
    check(materia.cad.parametric.DocumentCodec.decodeFingerprint(otherRecord, CadKit.ShapeKind.Face).name == null,
      "other rules' names are dropped");
    final unversionedRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields));
    check(materia.cad.parametric.DocumentCodec.decodeFingerprint(unversionedRecord, CadKit.ShapeKind.Face).name == null,
      "unversioned names are dropped");
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "NamingSmoke: " + message;
  }
}
