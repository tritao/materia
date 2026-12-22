package cadkit.parametric;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Axis;
import cadkit.modeling.Selection;
import cadkit.modeling.Vector;

/** Immutable geometric intent, evaluated afresh on each staged result.
 * This is a query, not a claim of persistent topological identity.
 */
class SelectionRecipe {
  public final kind:String;
  public final geometry:String;
  public final parallel:Null<Vector>;
  public final position:String;
  public final axis:Vector;
  public final expectedCount:Int;
  public final tolerance:Float;
  public final elementName:Null<String>;

  public function new(kind:String,
      geometry:String = "any",
      ?parallel:Vector,
      position:String = "all",
      ?axis:Vector,
      expectedCount:Int = 1,
      tolerance:Float = 0.000001,
      ?elementName:String) {
    if (elementName != null && (kind != "face" || geometry != "plane" || parallel == null || position != "all"
        || expectedCount != 1 || elementName == "" || !cadkit.ElementNames.isStrong(elementName)))
      throw new ParametricError("A named support needs a strong face name and a plane normal");
    if (kind != "edge" && kind != "face") throw new ParametricError("selection kind must be edge or face");
    if (geometry != "any" && !(kind == "edge" && (geometry == "line" || geometry == "circle"))
      && !(kind == "face" && geometry == "plane")) throw new ParametricError("unsupported selection geometry");
    if (position != "all" && position != "min"
      && position != "max" && position != "ends") throw new ParametricError("invalid selection position");
    if (expectedCount < 1
      || !Math.isFinite(tolerance) || tolerance < 0) throw new ParametricError("invalid selection count or tolerance");
    this.elementName = elementName;
    this.kind = kind;
    this.geometry = geometry;
    this.parallel = parallel == null ? null : parallel.normalized();
    this.position = position;
    this.axis = axis == null ? Vector.Z() : axis.normalized();
    this.expectedCount = expectedCount;
    this.tolerance = tolerance;
  }

  /** Returns owned shapes; throws on changed cardinality, preserving ambiguity. */
  public function resolve(shape:Shape):Array<Shape> {
    final name = elementName;
    if (name != null) {
      final match = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name);
      if (match.state != ReferenceState.Resolved) {
        final reason = match.state == ReferenceState.Ambiguous ? "split or ambiguous" : "missing";
        throw new ParametricError('Support face "$name" is $reason. Select its replacement.', match.state);
      }
      final face = shape.subshape(CadKit.ShapeKind.Face, match.index);
      final normal = parallel;
      if (normal == null || face.surfaceKind() != CadKit.SurfaceKind.Plane
          || Vector.fromNative(face.faceNormal()).normalized().dot(normal) < 1 - 1e-8) {
        face.close();
        throw new ParametricError("The support face changed orientation or is no longer planar", ReferenceState.Unresolved);
      }
      return [face];
    }
    var selection = Selection.from(shape, kind == "edge" ? CadKit.ShapeKind.Edge : CadKit.ShapeKind.Face);
    defer selection.close();
    if (geometry == "line") selection.curve(CadKit.CurveKind.Line);
    if (geometry == "circle") selection.curve(CadKit.CurveKind.Circle);
    if (geometry == "plane") selection.surface(CadKit.SurfaceKind.Plane);
    if (parallel != null) selection.parallel(new Axis(new Vector(), parallel));
    var direction = new Axis(new Vector(), axis);
    if (position == "min" || position == "max") selection.extreme(direction, position == "max", tolerance);
    if (position == "ends" && selection.count() > 0) {
      selection.sortByAxis(direction);
      var first = selection.at(0);
      var last = selection.at(selection.count() - 1);
      var lo = 0.0;
      var hi = 0.0;
      {
        defer {
          first.close();
          last.close();
        }
        lo = Selection.center(first).dot(axis);
        hi = Selection.center(last).dot(axis);
      }
      selection.filter(s -> {
        var value = Selection.center(s).dot(axis);
        return Math.abs(value - lo) <= tolerance || Math.abs(value - hi) <= tolerance;
      });
    }
    var count = selection.count();
    if (count != expectedCount)
      throw new ParametricError("selection expected " + expectedCount + " " + kind + " elements, matched " + count,
        count == 0 ? ReferenceState.Unresolved : ReferenceState.Ambiguous);
    var result = selection.all();
    return result;
  }
}
