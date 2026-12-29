package materia.cad.parametric;

import materia.cad.Shape;
import std.json.Json;

/** A single authored pick must resolve to exactly that edge on the source solid. */
class HxonEdgeSelector {
  public static function recipe(name:String, geometry:String):SelectionRecipe {
    DocumentHxon.requireStableName(name);
    return SelectionRecipe("edge", geometry, null, "all", null, 1, {elementName: name});
  }

  public static function capture(shape:Shape, edge:Shape):{name:String, geometry:String} {
    final geometry = switch edge.curveKind() {
      case CadKit.CurveKind.Line: "line";
      case CadKit.CurveKind.Circle: "circle";
      default: throw ParametricError("Select a straight or circular edge");
    };
    final name = edge.elementName(CadKit.ShapeKind.Edge, 0);
    final found = recipe(name, geometry).resolve(shape)[0];
    defer found.close();
    if (!found.sameAs(edge)) throw ParametricError("The edge cannot be identified uniquely");
    return {name: name, geometry: geometry};
  }

  public static function fields(shape:Shape, edge:Shape):String {
    final pick = capture(shape, edge);
    return 'edge_geometry = "${pick.geometry}" edge_name = ${Json.print(Text(pick.name))}';
  }
}
