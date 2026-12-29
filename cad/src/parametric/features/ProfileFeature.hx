package materia.cad.parametric.features;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParametricError;
import materia.cad.sketch.ProfileCurve;
import materia.cad.sketch.ProfileGeometry;
import materia.cad.sketch.ProfileRegion;

/**
 * One edge of a profile, in its plane's own x/y: a straight edge, an arc about `centre` from `start` to `end` (radians),
 * an interpolating spline through `points` (at least three, in order), or a named one.
 */
enum ProfileEdge {
  Straight(from:Vector, to:Vector);
  Arc(centre:Vector, radius:Float, start:Float, end:Float, clockwise:Bool);
  Spline(points:Array<Vector>);
  Named(name:String, edge:ProfileEdge);
}

/** A dimension a profile shows beside it: what code computed, never something the profile is solved from. */
typedef ProfileDimension = {name:String, value:Float};

/**
 * A closed profile face whose edges code computed, or one arc closing on itself (a circle): each edge named (`e<k>` by
 * position when not), so the faces a sweep makes from it are named after its edges (`DocumentBuilder.sweptFace`). Nothing is
 * solved: changing the part means re-running the code that computed it. `dimensions` are annotations for display.
 */
class ProfileFeature extends Feature {
  public final edges:Array<{name:String, edge:ProfileEdge}>;
  public final dimensions:Array<ProfileDimension>;

  public function new(edges:Array<ProfileEdge>, public final plane:Plane, ?dimensions:Array<ProfileDimension>) {
    super();
    final circle = edges.length == 1 && switch edges[0] {
      case Arc(_, _, _, _, _) | Named(_, Arc(_, _, _, _, _)): true;
      default: false;
    }
    if (edges.length < 2
      && !circle) {
      throw ParametricError("a profile needs at least two edges, or one arc closing on itself");
    }
    final names:Map<String, Bool> = Map();
    this.edges = [for (i in 0...edges.length) {
      final named = switch edges[i] {
        case Named(name, edge): {name: name, edge: edge};
        default: {name: 'e$i', edge: edges[i]};
      }
      if (named.edge is Named(_, _)) {
        throw ParametricError('profile edge "${named.name}" is named twice');
      }
      if (names.exists(named.name)) throw ParametricError('a profile names two edges "${named.name}"');
      names.set(named.name, true);
      named;
    }];
    this.dimensions = dimensions?.copy() ?? [];
  }

  override public function serializationType():String return "profile";

  /** The edges as one region of exact curves, named as a sketch's are, so swept faces get the same names either way. */
  public function geometry():ProfileGeometry {
    final curves = [for (edge in edges) switch edge.edge {
      case Straight(from, to): ProfileCurve(edge.name, from, to);
      case Arc(centre, radius, start, end, clockwise):
        var sweep = end - start;
        if (clockwise) {
          while (sweep >= 0) sweep -= 2 * Math.PI;
        } else {
          while (sweep <= 0) sweep += 2 * Math.PI;
        }
        ProfileCurve(edge.name, point(centre, radius, start), point(centre, radius, end), {
          center: centre,
          radius: radius,
          startAngle: start,
          sweep: sweep
        });
      case Spline(points): ProfileCurve.spline(edge.name, points);
      case Named(_, _): throw ParametricError('profile edge "${edge.name}" is named twice');
    }];
    final ids = [for (edge in edges) edge.name];
    std.Comparison.sort(ids);
    return ProfileGeometry(plane, [ProfileRegion("r." + ids.join("+"), curves, [])]);
  }

  static function point(centre:Vector, radius:Float, angle:Float):Vector
    return Vector(centre.x + radius * Math.cos(angle), centre.y + radius * Math.sin(angle));

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final profile = geometry().build();
    defer profile.close();
    final face = profile.shape.cloneShape();
    return EvaluationResult.fromShape(face);
  }
}
