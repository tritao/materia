package cadkit.parametric;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Axis;
import cadkit.modeling.Selection;
import cadkit.modeling.Vector;

/** Resolve a named pick or a geometric query against each staged result. */
class SelectionRecipe {
  public final kind:String;
  public final geometry:String;
  public final parallel:Null<Vector>;
  public final position:String;
  public final axis:Vector;
  public final expectedCount:Int;
  public final tolerance:Float;
  public final selectionSet:Null<SelectionSet>;
  public final elementName:Null<String>;

  public function new(kind:String,
      geometry:String = "any",
      ?parallel:Vector,
      position:String = "all",
      ?axis:Vector,
      expectedCount:Int = 1,
      tolerance:Float = 0.000001,
      ?elementName:String,
      ?selectionSet:SelectionSet) {
    this.selectionSet = selectionSet;
    if (selectionSet != null && (kind != "edge" || elementName != null || parallel != null || geometry != "any"
      || position != "all" || expectedCount != selectionSet.count)) {
      throw new ParametricError("Invalid explicit edge set");
    }
    if (elementName != null) {
      if (position != "all" || expectedCount != 1 || elementName == "" || !cadkit.ElementNames.isStrong(elementName))
        throw new ParametricError("A named pick requires one strong topology name");
      if (kind == "face" && (geometry != "plane" || parallel == null))
        throw new ParametricError("A named support needs a plane normal");
      if (kind == "edge"
        && parallel != null) {
        throw new ParametricError("A named edge cannot specify a direction query");
      }
    }
    if (kind != "edge" && kind != "face") throw new ParametricError("selection kind must be edge or face");
    if (geometry != "any" && !(kind == "edge" && (geometry == "line" || geometry == "circle"))
      && !(kind == "face" && geometry == "plane")) {
      throw new ParametricError("unsupported selection geometry");
    }
    if (position != "all" && position != "min"
      && position != "max" && position != "ends") {
      throw new ParametricError("invalid selection position");
    }
    if (expectedCount < 1
      || !Math.isFinite(tolerance) || tolerance < 0) {
      throw new ParametricError("invalid selection count or tolerance");
    }
    this.elementName = elementName;
    this.kind = kind;
    this.geometry = geometry;
    this.parallel = parallel?.normalized();
    this.position = position;
    this.axis = axis?.normalized() ?? Vector.Z();
    this.expectedCount = expectedCount;
    this.tolerance = tolerance;
  }

  /** Returns owned shapes; throws on changed cardinality, preserving ambiguity. */
  public function resolve(shape:Shape):Array<Shape> {
    if (selectionSet != null) return selectionSet.resolve(shape);
    final name = elementName;
    if (name != null) {
      final target = kind == "edge" ? CadKit.ShapeKind.Edge : CadKit.ShapeKind.Face;
      final match = TopologyResolver.resolveName(shape, target, name);
      if (match.state != ReferenceState.Resolved) {
        final reason = match.state == ReferenceState.Ambiguous ? "split or ambiguous" : "missing";
        throw new ParametricError('Support $kind "$name" is $reason. Select its replacement.', match.state);
      }
      if (kind == "edge") {
        final edge = shape.subshape(target, match.index);
        if ((geometry == "line" && edge.curveKind() != CadKit.CurveKind.Line)
          || (geometry == "circle" && edge.curveKind() != CadKit.CurveKind.Circle)) {
          edge.close();
          throw new ParametricError("The selected edge changed curve type", ReferenceState.Unresolved);
        }
        return [edge];
      }
      final face = shape.subshape(target, match.index);
      final normal = parallel;
      if (normal == null || face.surfaceKind() != CadKit.SurfaceKind.Plane
        || Vector.fromNative(face.faceNormal()).normalized().dot(normal) < 1 - 1e-8) {
        face.close();
        throw new ParametricError("The support face changed orientation or is no longer planar",
          ReferenceState.Unresolved);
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
    if (count != expectedCount) {
      throw new ParametricError("selection expected " + expectedCount + " " + kind + " elements, matched " + count,
        count == 0 ? ReferenceState.Unresolved : ReferenceState.Ambiguous);
    }
    var result = selection.all();
    return result;
  }
}
