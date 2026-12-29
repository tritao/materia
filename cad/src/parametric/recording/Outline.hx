package materia.cad.parametric.recording;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.ProfileFeature.ProfileDimension;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;

private class OutlinePoint {
  /** Whether the author named the edge into this point (`to`, `close(name)`), rather than it being numbered. */
  public var named:Bool;

  public function new(public final at:Vector, public var edge:String, named:Bool, public var round:Float,
      public var roundName:String) {
    this.named = named;
  }
}

/** One corner as drawn: where the edge before it ends and the edge after it starts, and the arc between when it is rounded. */
private typedef Corner = {
  var enter:Vector;
  var leave:Vector;
  var ?centre:Vector;
  var startAngle:Float;
  var endAngle:Float;
  var clockwise:Bool;
}

/**
 * A closed outline drawn point to point in a plane's own x/y, every edge named: the straight edge into each point (by `to`, or
 * `e<k>` when drawn with `line`), and the arc that rounds a corner. Swept by `turned` or `extruded`, each edge's face is named
 * after it (`DocumentBuilder.sweptFace`), so
 * a face keeps its name when the outline gains or loses other edges. A turned part is the outline of its half-section in
 * (radius, z), revolved about the Z axis.
 *
 * It records the profile code computed (`DocumentBuilder.profile`); nothing is solved, so any corner can be rounded. Each named
 * straight edge that is vertical or horizontal shows its position (`<edge>.x`, `<edge>.y`) and each round its radius
 * (`<round>.radius`) beside the profile; changing the part means changing the code's inputs.
 */
class Outline {
  final points:Array<OutlinePoint> = [];
  var closed = false;

  public function new(x:Float, y:Float) points.push(OutlinePoint(Vector(x, y, 0), "", false, 0, ""));

  /** A straight edge called `name` from the last point to (x, y); an edge of no length is left out. */
  public function to(name:String, x:Float, y:Float):Outline return add(checkedName(name), true, x, y);

  /**
   * A straight edge from the last point to (x, y) that nothing refers to, named `e<k>` after its point: name the edges whose
   * faces or dimensions something else uses (`to`), draw the rest with this.
   */
  public function line(x:Float, y:Float):Outline return add('e${points.length}', false, x, y);

  function add(name:String, named:Bool, x:Float, y:Float):Outline {
    if (closed) throw ParametricError("the outline is already closed");
    final last = points[points.length - 1].at;
    if (Math.abs(last.x - x) < 1e-9 && Math.abs(last.y - y) < 1e-9) return this;
    points.push(OutlinePoint(Vector(x, y, 0), name, named, 0, ""));
    return this;
  }

  /** Rounds the corner at the last point with an arc called `name` of `radius`, tangent to the edges either side of it. */
  public function round(name:String, radius:Float):Outline {
    if (!(radius > 0)) throw ParametricError("a rounded corner needs a positive radius");
    if (points.length == 1) throw ParametricError("the outline's first corner cannot be rounded");
    final point = points[points.length - 1];
    point.round = radius;
    point.roundName = checkedName(name);
    return this;
  }

  /** Closes the outline with a straight edge back to the first point, called `name` or else `e0`. */
  public function close(?name:String):Outline {
    if (closed) throw ParametricError("the outline is already closed");
    if (points.length < 3) throw ParametricError("an outline needs at least three points");
    points[0].edge = name == null ? "e0" : checkedName(name);
    points[0].named = name != null;
    closed = true;
    return this;
  }

  /** The outline's edges in order, each named, for `DocumentBuilder.profile`. */
  public function edges():Array<ProfileEdge> {
    final corners = layout();
    final n = points.length;
    final result:Array<ProfileEdge> = [];
    for (i in 0...n) {
      final from = corners[(i + n - 1) % n].leave;
      final to = corners[i].enter;
      if (to.subtract(from).length() > 1e-9) result.push(Named(points[i].edge, Straight(from, to)));
      final corner = corners[i];
      final centre = corner.centre;
      if (centre != null) {
        result.push(Named(points[i].roundName,
          Arc(centre, points[i].round, corner.startAngle, corner.endAngle, corner.clockwise)));
      }
    }
    return result;
  }

  /** What the profile shows: each named vertical or horizontal edge's position and each round's radius. */
  public function dimensions():Array<ProfileDimension> {
    final corners = layout();
    final n = points.length;
    final result:Array<ProfileDimension> = [];
    for (i in 0...n) {
      final name = points[i].edge;
      final from = corners[(i + n - 1) % n].leave;
      final to = corners[i].enter;
      if (points[i].named) {
        if (Math.abs(to.x - from.x) < 1e-9) result.push({name: '$name.x', value: to.x});
        else if (Math.abs(to.y - from.y) < 1e-9) result.push({name: '$name.y', value: to.y});
      }
      if (points[i].round > 0) result.push({name: '${points[i].roundName}.radius', value: points[i].round});
    }
    return result;
  }

  /** The outline as a profile in `plane`. */
  public function profile(b:DocumentBuilder, plane:Plane):ProfileFeature return b.profile(edges(), plane, dimensions());

  /**
   * The outline's half-section in (radius, z) revolved about the vertical axis through `axis` (the Z axis when omitted), a full
   * turn or `angle` from the +X side; its faces are named by `sweptFace`.
   */
  public function turned(b:DocumentBuilder, ?axis:Vector, angle:Float = 2 * Math.PI):Feature {
    final at = axis ?? Vector(0, 0, 0);
    return b.revolve(profile(b, Plane(at, Vector.X(), Vector.Y().scale(-1))), at, Vector.Z(), angle);
  }

  /** The outline in `plane` extruded `depth` along its normal (or `direction`). */
  public function extruded(b:DocumentBuilder, plane:Plane, depth:Float, ?direction:Vector):Feature
    return b.extrude(profile(b, plane), depth, direction);

  /** Every corner's ends and arc, checking that names are distinct and rounded corners leave their edges some length. */
  function layout():Array<Corner> {
    if (!closed) throw ParametricError("the outline is not closed");
    final n = points.length;
    final corners:Array<Corner> = [];
    final names:Map<String, Bool> = Map();
    for (point in points) {
      for (name in point.round > 0 ? [point.edge, point.roundName] : [point.edge]) {
        if (names.exists(name)) throw ParametricError('the outline names two edges "$name"');
        names.set(name, true);
      }
    }
    for (i in 0...n) {
      final point = points[i];
      final corner = point.at;
      if (point.round == 0) {
        corners.push({enter: corner, leave: corner, startAngle: 0, endAngle: 0, clockwise: false});
        continue;
      }
      final before = points[(i + n - 1) % n].at;
      final after = points[(i + 1) % n].at;
      final d1 = before.subtract(corner).normalized();
      final d2 = after.subtract(corner).normalized();
      final angle = Math.acos(Math.max(-1, Math.min(1, d1.dot(d2))));
      if (angle < 1e-6
        || Math.PI - angle < 1e-6) {
        throw ParametricError('corner "${point.roundName}" is not a corner');
      }
      final reach = point.round / Math.tan(angle / 2);
      final into = corner.add(d1.scale(reach));
      final out = corner.add(d2.scale(reach));
      final centre = corner.add(d1.add(d2).normalized().scale(point.round / Math.sin(angle / 2)));
      final turn = (corner.x - before.x) * (after.y - corner.y) - (corner.y - before.y) * (after.x - corner.x);
      corners.push({
        enter: into,
        leave: out,
        centre: centre,
        startAngle: Math.atan2(into.y - centre.y, into.x - centre.x),
        endAngle: Math.atan2(out.y - centre.y, out.x - centre.x),
        clockwise: turn < 0
      });
    }
    for (i in 0...n) {
      final before = points[(i + n - 1) % n].at;
      final at = points[i].at;
      final from = corners[(i + n - 1) % n].leave;
      final to = corners[i].enter;
      if (to.subtract(from).length() > at.subtract(before).length() + 1e-9
        || to.subtract(from).dot(at.subtract(before)) < -1e-12) {
        throw ParametricError('the rounded corners either side of edge "${points[i].edge}" overlap');
      }
    }
    return corners;
  }

  /** Names keep to the characters a face name carries as they are: letters, digits, `-`, `_` and `.`. */
  static function checkedName(name:String):String {
    if (name == null || name == "") throw ParametricError("an outline edge needs a name");
    for (c in name.codePoints()) {
      if (!((c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code) || (c >= "0".code && c <= "9".code)
        || c == "-".code || c == "_".code || c == ".".code)) {
        throw ParametricError('outline edge name "$name" has a character a face name escapes');
      }
    }
    return name;
  }
}
