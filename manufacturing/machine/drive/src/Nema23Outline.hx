package materia.machine.motion;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.recording.DocumentBuilder;

/**
 * The square NEMA 23 housing section that vendor models share: straight sides `half` from the axis, a convex fillet of radius
 * `fillet` at each side's ends, and a concave relief of radius `relief` about each mounting-hole centre (`hole`, `hole`). Every
 * joint is tangent, so an outline `inset` inwards is the same outline with its sides moved in and its radii changed.
 */
class Nema23Outline {
  public static function edges(half:Float, fillet:Float, hole:Float, relief:Float, inset:Float = 0):Array<ProfileEdge> {
    final a = half - fillet;
    final b = hole - relief - fillet;
    final r = fillet - inset;
    final rr = relief + inset;
    final side = half - inset;
    final result:Array<ProfileEdge> = [];
    for (q in 0...4) {
      final turn = q * Math.PI / 2;
      final c = Math.cos(turn);
      final s = Math.sin(turn);
      function p(x:Float, y:Float):Vector return Vector(x * c - y * s, x * s + y * c, 0);
      result.push(Straight(p(side, 0), p(side, b)));
      result.push(Arc(p(a, b), r, turn, turn + Math.PI / 2, false));
      result.push(Straight(p(a, b + r), p(hole, hole - rr)));
      result.push(Arc(p(hole, hole), rr, turn - Math.PI / 2, turn - Math.PI, true));
      result.push(Straight(p(hole - rr, hole), p(b + r, a)));
      result.push(Arc(p(b, a), r, turn, turn + Math.PI / 2, false));
      result.push(Straight(p(b, side), p(0, side)));
    }
    return result;
  }

  /** The outline's prism from z = top down by `depth`. */
  public static function prism(b:DocumentBuilder, edges:Array<ProfileEdge>, top:Float, depth:Float):Feature
    return b.extrude(b.profile(edges, Plane(Vector(0, 0, top), Vector.X(), Vector.Z())), depth,
      Vector.Z().scale(-1));
}
