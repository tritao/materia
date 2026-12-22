package cadkit.parametric;

import cadkit.modeling.Vector;
import cadkit.modeling.Plane;
import cadkit.sketch.FaceWorkplane;
import std.json.Json;

/** Both sketch and hole authoring must resolve the same face when HXD is reopened. */
class HxdFaceSupport {
  public final normal:Vector;
  public final name:String;
  public final plane:Plane;

  public static function recipe(normal:Vector, name:Null<String>, position:String, explicitPosition:Bool):SelectionRecipe {
    if (name == null) return new SelectionRecipe("face", "plane", normal, position, normal);
    if (explicitPosition) throw new ParametricError("Choose either face_name or face_position");
    // Runtime feature numbers can change on an unrelated insertion, including inside profile names.
    if (!cadkit.ElementNames.creatorTag(name).startsWith("hxd-") || std.regex.Regex.compile("(^|[^a-z0-9_-])f[0-9]+:").unwrap().isMatch(name))
      throw new ParametricError("Assign persistent IDs to the features that create the support face");
    return new SelectionRecipe("face", "plane", normal, "all", normal, 1, 0.000001, name);
  }

  public function new(doc:DocumentHxd, index:Int, xDirection:Vector->Vector) {
    final shape = doc.result();
    if (index < 0 || index >= shape.subshapeCount(CadKit.ShapeKind.Face)) throw new ParametricError("Select a face again");
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) throw new ParametricError("Select a flat face");
    normal = Vector.fromNative(face.faceNormal()).normalized();
    name = shape.elementName(CadKit.ShapeKind.Face, index);
    final selection = recipe(normal, name, "max", false);
    plane = FaceWorkplane.resolve(shape, selection, xDirection(normal), 0, false, new EvaluationContext(doc.document));
  }

  public function fields():String
    return 'face_axis = [${normal.x}, ${normal.y}, ${normal.z}] face_name = ${Json.print(Text(name))}';
}
