import CadKit;
import cadkit.ElementNames;
import cadkit.Shape;

/** Topological names seen from Haxe (plans/TOPOLOGICAL_NAMING.md, TN1): the core's names cross the ABI intact. */
class NamingSmoke {
  public static function run():Void {
    check(Shape.namingScheme() == 1, "naming scheme 1");
    var box = Shape.box(10, 20, 30);
    var faces = box.elementNames(CadKit.ShapeKind.Face);
    check(faces.length == 6 && faces.indexOf("box.+z") >= 0, "box faces are named by role: " + faces.join(","));
    check(box.elementNames(CadKit.ShapeKind.Edge).indexOf("E(box.+x|box.+z)") >= 0,
      "box edges are named by their faces");
    var stamped = box.stamped("f3", []);
    check(stamped.elementNames(CadKit.ShapeKind.Face).indexOf("f3:box.+z") >= 0, "stamping tags new names");
    var moved = stamped.translate(cadkit.Geometry.vec3(1, 2, 3));
    var again = moved.stamped("f4", [stamped]);
    check(again.elementNames(CadKit.ShapeKind.Face).join(",") == stamped.elementNames(CadKit.ShapeKind.Face).join(","),
      "names carried through a move are not stamped again");
    var line = Shape.fromOwnedHandle(CadKit.lineChecked(cadkit.Geometry.vec3(0, 0, 0), cadkit.Geometry.vec3(1, 0, 0)));
    var named = line.withElementNames(CadKit.ShapeKind.Edge, ["rectangle edge"]);
    check(named.elementName(CadKit.ShapeKind.Edge, 0) == "rectangle%20edge", "seeded ids are escaped");
    // Face descriptors (what an editor without the B-rep matches mates on) carry the names.
    var descriptors = cadkit.parametric.GeometricConnectors.describeFaces(stamped);
    check(descriptors.indexOf('"name":"f3:box.+z"') >= 0, "face descriptors carry names");
    checkSolidsAliasesLabels();
    checkDeleted();
    checkScheme();
    for (shape in [named, line, again, moved, stamped, box]) shape.close();
  }

  /** Bodies are named, a merged face is found by any of its names, and names read as words (TN9). */
  static function checkSolidsAliasesLabels():Void {
    var a = Shape.box(10, 20, 30).stamped("a", []);
    var b = Shape.box(10, 20, 30).stamped("b", []);
    var fused = a.fuse(b);
    check(fused.elementNames(CadKit.ShapeKind.Solid).join(",") == "a:solid",
      "the fused body keeps a's name: " + fused.elementNames(CadKit.ShapeKind.Solid).join(",")
      + " / " + fused.elementAliases(CadKit.ShapeKind.Solid).join(","));
    var top = fused.elementNames(CadKit.ShapeKind.Face).indexOf("a:box.+z");
    check(top >= 0 && fused.elementAliases(CadKit.ShapeKind.Face)[top].indexOf("b:box.+z") >= 0,
      "b's name is an alias");
    var wanted = cadkit.parametric.TopologyFingerprint.fromData(CadKit.ShapeKind.Face,
      CadKit.SurfaceKind.Plane,
      CadKit.CurveKind.Unknown,
      1e6,
      1e6,
      1e6,
      0,
      0,
      1,
      1,
      true,
      "b:box.+z");
    var found = cadkit.parametric.TopologyResolver.resolve(fused, wanted, CadKit.ShapeKind.Face);
    check(found.index == top && found.method == cadkit.parametric.TopologyResolution.ResolutionMethod.Name,
      "a reference to b's top finds the merged face by its alias");
    check(ElementNames.label("f7:fillet(E(f3:box.+x|f3:box.+z))")
      == "f7 \u203A fillet of f3 \u203A edge between right and top",
      "names read as words: " + ElementNames.label("f7:fillet(E(f3:box.+x|f3:box.+z))"));
    for (shape in [fused, b, a]) shape.close();
  }

  /** A reference whose name was made by a feature the document no longer has is `Deleted`, not merely lost. */
  static function checkDeleted():Void {
    var document = new cadkit.parametric.Document();
    var box = document.add(cadkit.parametric.features.BlockFeature.corner(10, 20, 30));
    var fillet = document.add(new cadkit.parametric.features.FilletFeature(box, 1));
    document.recompute();
    var gone = cadkit.parametric.TopologyFingerprint.fromData(CadKit.ShapeKind.Face,
      CadKit.SurfaceKind.Plane,
      CadKit.CurveKind.Unknown,
      1e6,
      1e6,
      1e6,
      0,
      0,
      1,
      1,
      true,
      "f99:box.+z");
    var reference = cadkit.parametric.TopologyReference.fromFingerprint(fillet, CadKit.ShapeKind.Face, gone, box);
    check(reference.remap() == cadkit.parametric.ReferenceState.Deleted,
      "a reference made by a missing feature is Deleted");
    var lost = cadkit.parametric.TopologyFingerprint.fromData(CadKit.ShapeKind.Face,
      CadKit.SurfaceKind.Plane,
      CadKit.CurveKind.Unknown,
      1e6,
      1e6,
      1e6,
      0,
      0,
      1,
      1,
      true,
      "f1:box.+w");
    var other = cadkit.parametric.TopologyReference.fromFingerprint(fillet, CadKit.ShapeKind.Face, lost, box);
    check(other.remap() == cadkit.parametric.ReferenceState.Unresolved,
      "a lost element of an existing feature is Unresolved");
    document.close();
  }

  /** A stored name from other naming rules is dropped on load (TN-D13); one from today's rules is kept. */
  static function checkScheme():Void {
    var baseFields = [
      new std.json.JsonField("surface", std.json.JsonValue.Text("plane")),
      new std.json.JsonField("curve", std.json.JsonValue.Text("unknown")),
      new std.json.JsonField("x", std.json.JsonValue.Number(0)),
      new std.json.JsonField("y", std.json.JsonValue.Number(0)),
      new std.json.JsonField("z", std.json.JsonValue.Number(0)),
      new std.json.JsonField("dx", std.json.JsonValue.Number(0)),
      new std.json.JsonField("dy", std.json.JsonValue.Number(0)),
      new std.json.JsonField("dz", std.json.JsonValue.Number(1)),
      new std.json.JsonField("measure", std.json.JsonValue.Number(1)),
      new std.json.JsonField("name", std.json.JsonValue.Text("f1:box.+z"))
    ];
    var currentRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields.concat([
      new std.json.JsonField("naming", std.json.JsonValue.Integer(std.Int64.ofInt(Shape.namingScheme())))
    ])));
    check(cadkit.parametric.DocumentCodec.decodeFingerprint(currentRecord, CadKit.ShapeKind.Face).name == "f1:box.+z",
      "current names load");
    var otherRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields.concat([
      new std.json.JsonField("naming", std.json.JsonValue.Integer(std.Int64.ofInt(Shape.namingScheme() + 1)))
    ])));
    check(cadkit.parametric.DocumentCodec.decodeFingerprint(otherRecord, CadKit.ShapeKind.Face).name == null,
      "other rules' names are dropped");
    var unversionedRecord = std.json.JsonValue.Object(std.json.JsonObject.of(baseFields));
    check(cadkit.parametric.DocumentCodec.decodeFingerprint(unversionedRecord, CadKit.ShapeKind.Face).name == null,
      "unversioned names are dropped");
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "NamingSmoke: " + message;
  }
}
