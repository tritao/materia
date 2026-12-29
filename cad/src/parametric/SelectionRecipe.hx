package materia.cad.parametric;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Selection;
import materia.cad.modeling.Vector;

/** Optional tolerance, persistent element name, or explicit edge set for `SelectionRecipe`. */
typedef SelectionRecipeOptions = {
  ?tolerance:Float,
  ?elementName:String,
  ?selectionSet:SelectionSet
}

/** Resolve a named pick or a geometric query against each staged result. */
class SelectionRecipe {
  public final parallel:Null<Vector>;
  public final axis:Vector;
  public final tolerance:Float;
  public final selectionSet:Null<SelectionSet>;
  public final elementName:Null<String>;

  public function new(public final kind:String,
      public final geometry:String = "any",
      ?parallel:Vector,
      public final position:String = "all",
      ?axis:Vector,
      public final expectedCount:Int = 1,
      ?options:SelectionRecipeOptions) {
    final tolerance = options?.tolerance ?? 0.000001;
    final elementName = options?.elementName;
    final selectionSet = options?.selectionSet;
    this.tolerance = tolerance;
    this.selectionSet = selectionSet;
    if (selectionSet != null && (kind != "edge" || elementName != null || parallel != null || geometry != "any"
      || position != "all" || expectedCount != selectionSet.count)) {
      throw ParametricError("Invalid explicit edge set");
    }
    if (elementName != null) {
      if (position != "all" || expectedCount != 1 || elementName == ""
        || !materia.cad.ElementNames.isStrong(elementName)) {
        throw ParametricError("A named pick requires one strong topology name");
      }
      if (kind == "face" && (geometry != "plane" || parallel == null))
        throw ParametricError("A named support needs a plane normal");
      if (kind == "edge"
        && parallel != null) {
        throw ParametricError("A named edge cannot specify a direction query");
      }
    }
    if (kind != "edge" && kind != "face") throw ParametricError("selection kind must be edge or face");
    if (geometry != "any" && !(kind == "edge" && (geometry == "line" || geometry == "circle"))
      && !(kind == "face" && geometry == "plane")) {
      throw ParametricError("unsupported selection geometry");
    }
    if (position != "all" && position != "min"
      && position != "max" && position != "ends") {
      throw ParametricError("invalid selection position");
    }
    if (expectedCount < 1
      || !Math.isFinite(tolerance) || tolerance < 0) {
      throw ParametricError("invalid selection count or tolerance");
    }
    this.elementName = elementName;
    this.parallel = parallel?.normalized();
    this.axis = axis?.normalized() ?? Vector.Z();
  }

  /** The indices in `shape` of what `resolve` returns. */
  public function indices(shape:Shape):Array<Int> {
    final found = resolve(shape);
    defer {
      for (element in found) element.close();
    }
    final target = kind == "edge" ? CadKit.ShapeKind.Edge : CadKit.ShapeKind.Face;
    final result:Array<Int> = [];
    for (i in 0...shape.subshapeCount(target)) {
      final candidate = shape.subshape(target, i);
      defer candidate.close();
      if (found.any(element -> element.sameAs(candidate))) result.push(i);
    }
    return result;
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
        throw ParametricError('Support $kind "$name" is $reason. Select its replacement.', match.state);
      }
      if (kind == "edge") {
        final edge = shape.subshape(target, match.index);
        if ((geometry == "line" && edge.curveKind() != CadKit.CurveKind.Line)
          || (geometry == "circle" && edge.curveKind() != CadKit.CurveKind.Circle)) {
          edge.close();
          throw ParametricError("The selected edge changed curve type", ReferenceState.Unresolved);
        }
        return [edge];
      }
      final face = shape.subshape(target, match.index);
      final normal = parallel;
      if (normal == null || face.surfaceKind() != CadKit.SurfaceKind.Plane
        || Vector.fromNative(face.faceNormal()).normalized().dot(normal) < 1 - 1e-8) {
        face.close();
        throw ParametricError("The support face changed orientation or is no longer planar",
          ReferenceState.Unresolved);
      }
      return [face];
    }
    final selection = Selection.from(shape, kind == "edge" ? CadKit.ShapeKind.Edge : CadKit.ShapeKind.Face);
    defer selection.close();
    if (geometry == "line") selection.curve(CadKit.CurveKind.Line);
    if (geometry == "circle") selection.curve(CadKit.CurveKind.Circle);
    if (geometry == "plane") selection.surface(CadKit.SurfaceKind.Plane);
    if (parallel != null) selection.parallel(Axis(Vector(), parallel));
    final direction = Axis(Vector(), axis);
    if (position == "min" || position == "max") selection.extreme(direction, position == "max", tolerance);
    if (position == "ends" && selection.count() > 0) {
      selection.sortByAxis(direction);
      final first = selection.at(0);
      final last = selection.at(selection.count() - 1);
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
        final value = Selection.center(s).dot(axis);
        return Math.abs(value - lo) <= tolerance || Math.abs(value - hi) <= tolerance;
      });
    }
    final count = selection.count();
    if (count != expectedCount) {
      throw ParametricError("selection expected " + expectedCount + " " + kind + " elements, matched " + count,
        count == 0 ? ReferenceState.Unresolved : ReferenceState.Ambiguous);
    }
    final result = selection.all();
    return result;
  }
}
