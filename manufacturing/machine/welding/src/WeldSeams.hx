package materia.machine.welding;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.welding.WeldSeam;
import materia.machine.welding.WeldSeam.JointType;
import materia.machine.welding.WeldSeam.SeamFace;

/** A member's geometry for seam finding: its occurrence id and its part, in the frame the seams are to be found in. Borrowed. */
typedef SeamMember = {
  var id:String;
  var part:Part;
}

/** Seams that join end to end, in welding order and each turned to run on from the one before. */
typedef SeamChain = {
  var seams:Array<WeldSeam>;
  /** The last seam ends where the first begins. */
  var closed:Bool;
}

/** One edge of a member's B-rep, for seam finding. */
class SeamEdge {
  /** The two faces that meet along the edge, as indices into the member's faces. */
  public final faces:Array<Int> = [];

  public function new(public final p0:Vector, public final p1:Vector, public final line:Bool) {}
}

/** One face of a member's B-rep, for seam finding. */
class SeamSurface {
  /** The outward normal and a point on the face; only planar faces take part in seams. */
  public final normal:Vector;
  /** The edge indices of each boundary loop, and which loop is the outer one. */
  public final loops:Array<Array<Int>> = [];
  public var outer:Int = 0;
  /** Every boundary edge as a chord, all loops together: curved edges are sampled. */
  public final chords:Array<Array<Vector>> = [];
  /** Chords of the outer loop only. */
  public final outline:Array<Vector> = [];

  public function new(public final name:String, public final planar:Bool, normal:Vector, public final centre:Vector) {
    this.normal = normal;
  }
}

/** A member's faces and edges with their adjacency, read once from its part. */
class SeamSolid {
  public final faces:Array<SeamSurface> = [];
  public final edges:Array<SeamEdge> = [];

  /** Samples per curved edge when it is read as chords. */
  static inline final CURVE_SAMPLES:Int = 16;

  function new(public final member:String) {}

  public static function of(member:SeamMember):SeamSolid {
    final result = SeamSolid(member.id);
    final shape = member.part.shape;
    final edgeShapes:Array<Shape> = [];
    final chordsOf:Array<Array<Vector>> = [];
    final faceShapes:Array<Shape> = [];
    try {
      for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        final e = shape.subshape(CadKit.ShapeKind.Edge, i);
        edgeShapes.push(e);
        final p0 = Vector.fromNative(e.positionAt(0));
        final p1 = Vector.fromNative(e.positionAt(1));
        final line = e.curveKind() == CadKit.CurveKind.Line;
        result.edges.push(SeamEdge(p0, p1, line));
        chordsOf.push(line ? [p0,
          p1] : [for (k in 0...CURVE_SAMPLES + 1) Vector.fromNative(e.positionAt(k / CURVE_SAMPLES))]);
      }
      final names = shape.elementNames(CadKit.ShapeKind.Face);
      for (j in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final f = shape.subshape(CadKit.ShapeKind.Face, j);
        faceShapes.push(f);
        final planar = f.surfaceKind() == CadKit.SurfaceKind.Plane;
        final face = SeamSurface(names[j],
          planar,
          planar ? Vector.fromNative(f.faceNormal()) : Vector(),
          planar ? Vector.fromNative(f.center()) : Vector());
        for (w in 0...f.subshapeCount(CadKit.ShapeKind.Wire)) {
          final wire = f.subshape(CadKit.ShapeKind.Wire, w);
          final loop:Array<Int> = [];
          for (k in 0...wire.subshapeCount(CadKit.ShapeKind.Edge)) {
            final edge = wire.subshape(CadKit.ShapeKind.Edge, k);
            for (index in 0...edgeShapes.length) {
              if (edgeShapes[index].sameAs(edge)) {
                loop.push(index);
                break;
              }
            }
            edge.close();
          }
          wire.close();
          face.loops.push(loop);
        }
        // The outer loop is the one that spans the most.
        var widest = -1.0;
        for (index in 0...face.loops.length) {
          final span = loopSpan(result.edges, face.loops[index]);
          if (span > widest) {
            widest = span;
            face.outer = index;
          }
        }
        // Chords, outline and edge-to-face adjacency.
        for (index in 0...face.loops.length) {
          for (edge in face.loops[index]) {
            final chain = chordsOf[edge];
            for (k in 0...chain.length - 1) {
              face.chords.push([chain[k], chain[k + 1]]);
              if (index == face.outer) face.outline.push(chain[k]);
              if (index == face.outer && k == chain.length - 2) face.outline.push(chain[k + 1]);
            }
            if (!result.edges[edge].faces.contains(j)) result.edges[edge].faces.push(j);
          }
        }
        result.faces.push(face);
      }
    } catch (error:Exception) {
      closeAll(edgeShapes);
      closeAll(faceShapes);
      throw error;
    }
    closeAll(edgeShapes);
    closeAll(faceShapes);
    return result;
  }

  static function closeAll(shapes:Array<Shape>):Void {
    for (shape in shapes) shape.close();
  }

  static function loopSpan(edges:Array<SeamEdge>, loop:Array<Int>):Float {
    if (loop.length == 0) return 0;
    var lowX = Math.POSITIVE_INFINITY;
    var lowY = Math.POSITIVE_INFINITY;
    var lowZ = Math.POSITIVE_INFINITY;
    var highX = Math.NEGATIVE_INFINITY;
    var highY = Math.NEGATIVE_INFINITY;
    var highZ = Math.NEGATIVE_INFINITY;
    for (index in loop) {
      for (p in [edges[index].p0, edges[index].p1]) {
        lowX = Math.min(lowX, p.x);
        lowY = Math.min(lowY, p.y);
        lowZ = Math.min(lowZ, p.z);
        highX = Math.max(highX, p.x);
        highY = Math.max(highY, p.y);
        highZ = Math.max(highZ, p.z);
      }
    }
    return Math.sqrt((highX
      - lowX) * (highX - lowX) + (highY - lowY) * (highY - lowY) + (highZ - lowZ) * (highZ - lowZ));
  }
}

private typedef SeamSide = {
  var member:String;
  var surface:SeamSurface;
}

/** A seam before it is named and given its process settings. */
typedef SeamCandidate = {
  var a:SeamFace;
  var b:SeamFace;
  var normalA:Vector;
  var normalB:Vector;
  var p0:Vector;
  var p1:Vector;
  var joint:JointType;
}

/**
 * Finds weld seams where two members meet, from their geometry alone.
 *
 * Two kinds of contact are looked for, both between planar faces:
 * - **Edge on face (fillet, lap).** An edge of one member lies on a face of the other, and the member's face
 *   that holds that edge lies flat against it (opposite normals). That face is the contact; the member's
 *   other face on the edge is the side face. The seam is the stretch of that edge where the other member's
 *   face continues past it, on the side the side face looks toward: the open side of the corner. Where the
 *   face stops (a flush end, or the edge of a plate), there is no corner and so no seam. Only edges on the
 *   contact face's outer boundary count, so the inside of a hollow section is left alone. The joint is a
 *   fillet when the contact is narrower than the side face is tall (a T-joint) and a lap when it is wider.
 * - **Edge to edge (butt, corner).** An edge of each member coincides, and the faces on either side that
 *   meet flat against each other are the contact. The seam is the groove the two other faces make.
 *
 * Each seam runs between one face of each member, named by the two faces' topological names. A tube
 * section's perimeter is one seam per side, since each side lies between a different pair of faces;
 * `chains` joins the sides that run on from one another.
 */
class WeldSeams {
  /** Two surfaces this close are touching, in millimetres: a bigger gap is a gap, not a seam. */
  public static inline final TOUCH:Float = 0.01;
  /** How far beside an edge to look for the other face, in millimetres. */
  static inline final PROBE:Float = 0.02;
  /** Tolerance on |cos| for parallel and opposite directions. */
  static inline final ANGLE:Float = 1e-6;

  /**
   * The seams between members `a` and `b`, in the frame their parts are in. Each carries the leg size, passes and
   * angles given. A pair that doesn't touch has none, so the result is empty.
   */
  public static function find(a:SeamMember,
      b:SeamMember,
      legSize:Float = 0,
      passes:Int = 1,
      travelAngle:Float = WeldSeam.PUSH_ANGLE,
      workAngle:Float = 0):Array<WeldSeam> {
    final solidA = SeamSolid.of(a);
    final solidB = SeamSolid.of(b);
    final found:Array<SeamCandidate> = [];
    onFaces(solidA, solidB, true, found);
    onFaces(solidB, solidA, false, found);
    coincident(solidA, solidB, found);
    return named(unique(found), legSize, passes, travelAngle, workAngle);
  }

  /** Edges of `x` that lie on faces of `y`: fillet and lap seams. `xFirst` says whether `x` is the pair's first member. */
  static function onFaces(x:SeamSolid, y:SeamSolid, xFirst:Bool, out:Array<SeamCandidate>):Void {
    for (index in 0...x.edges.length) {
      final edge = x.edges[index];
      final length = edge.p1.subtract(edge.p0).length();
      if (!edge.line || edge.faces.length != 2 || !(length > 1e-6)) continue;
      final direction = edge.p1.subtract(edge.p0).scale(1 / length);
      for (plane in y.faces) {
        if (!plane.planar || Math.abs(plane.normal.dot(edge.p0.subtract(plane.centre))) > TOUCH
          || Math.abs(plane.normal.dot(edge.p1.subtract(plane.centre))) > TOUCH) {
          continue;
        }
        for (k in 0...2) {
          final contact = x.faces[edge.faces[k]];
          final side = x.faces[edge.faces[1 - k]];
          if (!contact.planar || !side.planar || contact.normal.dot(plane.normal) > -1 + ANGLE) continue;
          if (contact.loops.length == 0 || !contact.loops[contact.outer].contains(index)) continue;
          // Where the corner is open: along the side face's normal, within the other member's face.
          final toward = inPlane(side.normal, plane.normal);
          if (toward == null) continue;
          for (span in spans(plane, edge.p0, direction, length, toward)) {
            final p0 = edge.p0.add(direction.scale(span.lo));
            final p1 = edge.p0.add(direction.scale(span.hi));
            final width = extent(contact.outline, edge.p0, toward.scale(-1));
            final height = extent(side.outline, edge.p0, plane.normal);
            out.push(candidate({member: x.member, surface: side},
              {member: y.member, surface: plane},
              xFirst,
              p0,
              p1,
              width > height ? JointType.Lap : JointType.Fillet));
          }
        }
      }
    }
  }

  /** Edges of `a` that coincide with edges of `b`, the faces flat against each other: butt and corner seams. */
  static function coincident(a:SeamSolid, b:SeamSolid, out:Array<SeamCandidate>):Void {
    for (ia in 0...a.edges.length) {
      final ea = a.edges[ia];
      if (!ea.line || ea.faces.length != 2) continue;
      for (ib in 0...b.edges.length) {
        final eb = b.edges[ib];
        if (!eb.line || eb.faces.length != 2) continue;
        final same = (ea.p0.subtract(eb.p0).length() <= TOUCH && ea.p1.subtract(eb.p1).length() <= TOUCH)
          || (ea.p0.subtract(eb.p1).length() <= TOUCH && ea.p1.subtract(eb.p0).length() <= TOUCH);
        if (!same) continue;
        for (ka in 0...2) {
          for (kb in 0...2) {
            final contactA = a.faces[ea.faces[ka]];
            final sideA = a.faces[ea.faces[1 - ka]];
            final contactB = b.faces[eb.faces[kb]];
            final sideB = b.faces[eb.faces[1 - kb]];
            if (!contactA.planar || !contactB.planar
              || !sideA.planar || !sideB.planar || contactA.normal.dot(contactB.normal) > -1 + ANGLE) {
              continue;
            }
            if (!contactA.loops[contactA.outer].contains(ia)
              || !contactB.loops[contactB.outer].contains(ib)) {
              continue;
            }
            // The contact faces must overlap beside the shared edge, not just meet along it.
            final into = inPlane(sideA.normal, contactA.normal);
            if (into == null) continue;
            final middle = ea.p0.add(ea.p1).scale(0.5);
            if (!inside(contactB, middle.subtract(into.scale(PROBE)))) continue;
            if (!(sideA.normal.add(sideB.normal).length() > 1e-6)) continue;
            final joint = sideA.normal.dot(sideB.normal) > 1 - ANGLE ? JointType.Butt : JointType.Corner;
            out.push({
              a: {member: a.member, face: sideA.name},
              b: {member: b.member, face: sideB.name},
              normalA: sideA.normal,
              normalB: sideB.normal,
              p0: ea.p0,
              p1: ea.p1,
              joint: joint
            });
          }
        }
      }
    }
  }

  static function candidate(own:SeamSide,
      other:SeamSide,
      ownFirst:Bool,
      p0:Vector,
      p1:Vector,
      joint:JointType):SeamCandidate {
    final ownFace:SeamFace = {member: own.member, face: own.surface.name};
    final otherFace:SeamFace = {member: other.member, face: other.surface.name};
    return ownFirst ? {
      a: ownFace,
      b: otherFace,
      normalA: own.surface.normal,
      normalB: other.surface.normal,
      p0: p0,
      p1: p1,
      joint: joint
    } : {
      a: otherFace,
      b: ownFace,
      normalA: other.surface.normal,
      normalB: own.surface.normal,
      p0: p0,
      p1: p1,
      joint: joint
    };
  }

  /** `v` projected into the plane with unit normal `normal`, as a unit vector, or null when it is square to the plane. */
  static function inPlane(v:Vector, normal:Vector):Null<Vector> {
    final projected = v.subtract(normal.scale(v.dot(normal)));
    return projected.length() < 1e-3 ? null : projected.normalized();
  }

  /** How far `points` reach from `origin` along `direction`. */
  static function extent(points:Array<Vector>, origin:Vector, direction:Vector):Float {
    var reach = 0.0;
    for (point in points) reach = Math.max(reach, point.subtract(origin).dot(direction));
    return reach;
  }

  /**
   * The stretches of the segment `origin + t * direction`, `t` in 0...`length`, where the face `plane` continues past it
   * toward `toward`. Cut where the face's boundary crosses or runs along the segment, and each piece tested at its middle.
   */
  static function spans(plane:SeamSurface, origin:Vector, direction:Vector, length:Float, toward:Vector):Array<{
    lo:Float,
    hi:Float
  }> {
    final breaks:Array<Float> = [0, length];
    final u = perpendicular(plane.normal), v = plane.normal.cross(u);
    function flat(p:Vector):{x:Float, y:Float} return {x: p.dot(u), y: p.dot(v)};
    final o = flat(origin), r = {x: direction.dot(u) * length, y: direction.dot(v) * length};
    for (chord in plane.chords) {
      final q0 = flat(chord[0]), q1 = flat(chord[1]);
      final s = {x: q1.x - q0.x, y: q1.y - q0.y}, w = {x: q0.x - o.x, y: q0.y - o.y};
      final denominator = r.x * s.y - r.y * s.x;
      final scale = length * Math.sqrt(s.x * s.x + s.y * s.y);
      if (Math.abs(denominator) > 1e-9 * Math.max(1, scale)) {
        final t = (w.x * s.y - w.y * s.x) / denominator, k = (w.x * r.y - w.y * r.x) / denominator;
        if (k >= -1e-9 && k <= 1 + 1e-9 && t >= 0 && t <= 1) breaks.push(t * length);
      } else if (Math.abs(w.x * r.y - w.y * r.x) <= TOUCH * length) {
        // Along the same line: the chord's ends cut the segment.
        for (p in [chord[0], chord[1]]) {
          final t = p.subtract(origin).dot(direction);
          if (t > 0 && t < length) breaks.push(t);
        }
      }
    }
    breaks.sort((a, b) -> std.Comparison.compare(a, b));
    final result:Array<{lo:Float, hi:Float}> = [];
    for (i in 0...breaks.length - 1) {
      final lo = breaks[i], hi = breaks[i + 1];
      if (hi - lo < 1e-4) continue;
      final middle = origin.add(direction.scale((lo + hi) / 2)).add(toward.scale(PROBE));
      if (!inside(plane, middle)) continue;
      if (result.length > 0 && lo - result[result.length - 1].hi < 1e-4) {
        result[result.length - 1] = {
          lo: result[result.length - 1].lo,
          hi: hi
        };
      }
      else {
        result.push({lo: lo, hi: hi});
      }
    }
    return result;
  }

  static function perpendicular(normal:Vector):Vector {
    final seed = Math.abs(normal.x) < 0.9 ? Vector.X() : Vector.Y();
    return seed.subtract(normal.scale(seed.dot(normal))).normalized();
  }

  /** Whether point `p`, in the plane of `face`, lies within it (even-odd over all its loops, so holes are outside). */
  static function inside(face:SeamSurface, p:Vector):Bool {
    final u = perpendicular(face.normal);
    final v = face.normal.cross(u);
    final px = p.dot(u);
    final py = p.dot(v);
    var within = false;
    for (chord in face.chords) {
      final x0 = chord[0].dot(u);
      final y0 = chord[0].dot(v);
      final x1 = chord[1].dot(u);
      final y1 = chord[1].dot(v);
      if ((y0 > py) != (y1 > py) && x0 + (py - y0) * (x1 - x0) / (y1 - y0) > px) within = !within;
    }
    return within;
  }

  /** Drops a seam found twice, from either member's side. */
  static function unique(found:Array<SeamCandidate>):Array<SeamCandidate> {
    final result:Array<SeamCandidate> = [];
    for (c in found) {
      var duplicate = false;
      for (other in result) {
        if (key(c) == key(other)
          && c.p0.add(c.p1).subtract(other.p0.add(other.p1)).length() <= 2 * TOUCH
          && Math.abs(c.p1.subtract(c.p0).length() - other.p1.subtract(other.p0).length()) <= TOUCH) {
          duplicate = true;
        }
      }
      if (!duplicate) result.push(c);
    }
    return result;
  }

  static function key(c:SeamCandidate):String {
    final first = '${c.a.member}:${c.a.face}';
    final second = '${c.b.member}:${c.b.face}';
    return std.Comparison.compare(first, second) < 0 ? '$first|$second' : '$second|$first';
  }

  /** Builds the seams: faces ordered by name, the direction of travel from the faces, pieces numbered along their pair. */
  static function named(found:Array<SeamCandidate>,
      legSize:Float, passes:Int, travelAngle:Float, workAngle:Float):Array<WeldSeam> {
    final oriented:Array<SeamCandidate> = [];
    for (c in found) {
      final first = '${c.a.member}:${c.a.face}';
      final second = '${c.b.member}:${c.b.face}';
      oriented.push(std.Comparison.compare(first, second) <= 0 ? c : {
        a: c.b,
        b: c.a,
        normalA: c.normalB,
        normalB: c.normalA,
        p0: c.p0,
        p1: c.p1,
        joint: c.joint
      });
    }
    final result:Array<WeldSeam> = [];
    final counts:Map<String, Int> = Map();
    for (c in oriented) {
      final known = counts.get(key(c));
      counts.set(key(c), known == null ? 1 : known + 1);
    }
    final seen:Map<String, Int> = Map();
    // Several seams between the same faces are numbered by where they lie along the seam's direction.
    oriented.sort(compareAlong);
    for (c in oriented) {
      final travel = c.normalA.cross(c.normalB);
      final along = c.p1.subtract(c.p0).normalized();
      // Faces that meet at an angle fix the direction; flat ones (a butt) go the positive way along the edge.
      final forward = travel.length() > 1e-6 ? travel.dot(along) >= 0 : firstPositive(along) >= 0;
      var piece = 0;
      final total = counts.get(key(c));
      if (total != null && total > 1) {
        final known = seen.get(key(c));
        piece = known == null ? 1 : known + 1;
        seen.set(key(c), piece);
      }
      result.push(WeldSeam(c.a,
        c.b,
        c.joint,
        {
          start: forward ? c.p0 : c.p1,
          stop: forward ? c.p1 : c.p0,
          normalA: c.normalA,
          normalB: c.normalB
        },
        {
          legSize: legSize,
          passes: passes,
          travelAngle: travelAngle,
          workAngle: workAngle
        },
        piece));
    }
    return result;
  }

  static function compareAlong(x:SeamCandidate, y:SeamCandidate):Int {
    final m = x.p0.add(x.p1);
    final n = y.p0.add(y.p1);
    if (Math.abs(m.x - n.x) > 1e-6) return m.x < n.x ? -1 : 1;
    if (Math.abs(m.y - n.y) > 1e-6) return m.y < n.y ? -1 : 1;
    return if (m.z < n.z) -1 else if (m.z > n.z) 1 else 0;
  }

  /** The sign of an edge's first significant component, to give flat seams a direction that does not depend on the edge. */
  static function firstPositive(direction:Vector):Float {
    for (c in [direction.x, direction.y, direction.z]) {
      if (Math.abs(c) > 1e-6) return c;
    }
    return 1;
  }

  /**
   * Groups seams into chains of seams that meet end to end, as around a tube's perimeter. Each chain is in welding order
   * and each seam is turned to run on from the one before; the first keeps its direction. `closed` is set for a loop.
   */
  public static function chains(seams:Array<WeldSeam>):Array<SeamChain> {
    final left = seams.copy();
    final result:Array<SeamChain> = [];
    while (left.length > 0) {
      final first = left.shift();
      if (first == null) throw "Cannot chain a missing weld seam";
      final chain = [first];
      var extended = true;
      while (extended) {
        extended = false;
        final end = chain[chain.length - 1].stop;
        for (i in 0...left.length) {
          final next = left[i];
          if (next.start.subtract(end).length() <= TOUCH) chain.push(next);
          else if (next.stop.subtract(end).length() <= TOUCH) chain.push(next.reversed());
          else continue;
          left.splice(i, 1);
          extended = true;
          break;
        }
      }
      final closed = chain.length > 1 && chain[0].start.subtract(chain[chain.length - 1].stop).length() <= TOUCH;
      result.push({seams: chain, closed: closed});
    }
    return result;
  }
}
