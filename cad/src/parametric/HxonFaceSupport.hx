package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sketch.FaceWorkplane;
import std.json.Json;

/** Both sketch and hole authoring must resolve the same face when HXON is reopened. */
class HxonFaceSupport {
  public final normal:Vector;
  public final name:String;
  public final plane:Plane;

  public static function recipe(normal:Vector, name:Null<String>, position:String,
      explicitPosition:Bool):SelectionRecipe {
    if (name == null) return SelectionRecipe("face", "plane", normal, position, normal);
    if (explicitPosition) throw ParametricError("Choose either face_name or face_position");
    DocumentHxon.requireStableName(name);
    return SelectionRecipe("face", "plane", normal, "all", normal, 1, {elementName: name});
  }

  public function new(doc:DocumentHxon, index:Int, xDirection:(Vector) -> Vector) {
    final shape = doc.result();
    if (index < 0
      || index >= shape.subshapeCount(CadKit.ShapeKind.Face)) {
      throw ParametricError("Select a face again");
    }
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) throw ParametricError("Select a flat face");
    normal = Vector.fromNative(face.faceNormal()).normalized();
    name = shape.elementName(CadKit.ShapeKind.Face, index);
    final selection = recipe(normal, name, "max", false);
    plane = FaceWorkplane.resolve(shape, selection, xDirection(normal), 0, false, EvaluationContext(doc.document));
  }

  public function fields():String
    return 'face_axis = [${normal.x}, ${normal.y}, ${normal.z}] face_name = ${Json.print(Text(name))}';
}
