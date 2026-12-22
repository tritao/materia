package cadkit.parametric;

import cadkit.Shape;
import cadkit.modeling.Vector;

/** Shared geometric selector for projected and dressed edges. */
class HxdEdgeSelector {
  public static function fields(shape:Shape, edge:Shape):String {
    final geometry = switch edge.curveKind() {
      case CadKit.CurveKind.Line: "line";
      case CadKit.CurveKind.Circle: "circle";
      default: throw new ParametricError("Select a straight or circular edge");
    };
    final direction = geometry == "line" ? Vector.fromNative(edge.tangentAt()).normalized() : null;
    final recipe = identify(shape, edge, geometry, direction);
    final parallel = direction == null ? "" : ' edge_parallel = [${direction.x}, ${direction.y}, ${direction.z}]';
    return 'edge_geometry = "$geometry"$parallel$recipe';
  }

  /** Prefer simple extrema. A transient topology index must never become the saved reference. */
  static function identify(shape:Shape, edge:Shape, geometry:String, direction:Null<Vector>):String {
    final axes = [[1,0,0], [0,1,0], [0,0,1], [1,1,0], [1,-1,0], [1,0,1], [1,0,-1],
      [0,1,1], [0,1,-1], [1,1,1], [1,1,-1], [1,-1,1], [1,-1,-1]];
    for (axis in axes) for (position in ["min", "max"]) {
      final recipe = new SelectionRecipe("edge", geometry, direction, position, new Vector(axis[0], axis[1], axis[2]));
      try {
        final found = recipe.resolve(shape)[0];
        defer found.close();
        if (found.sameAs(edge)) return ' edge_position = "$position" edge_axis = [${axis.join(", ")}]';
      } catch (problem:ParametricError) {
        if (problem.referenceState != ReferenceState.Ambiguous) throw problem;
      }
    }
    throw new ParametricError("No unique selector for this edge. Choose another edge.");
  }
}
