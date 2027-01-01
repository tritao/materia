package materia.framing;

import materia.framing.GeneralRoofFraming.EndCut;
import materia.framing.GeneralRoofFraming.RoofConnectionKind;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.MemberPose.Vec3;
import materia.framing.RoofTopology.RoofEdgeRole;
import materia.framing.RoofTopology.RoofFaceEdgeRef;
import materia.framing.RoofTopology.RoofFaceNode;

internal struct ScanHit {
  public final v:Float;
  public final edgeRef:RoofFaceEdgeRef;
}

/** End-cut, connection and face-scan geometry of `GeneralRoofFraming`. */
internal class GeneralRoofCuts {
  internal static function canonicalOrder(a:Vec3, b:Vec3, horizontalFirst:Bool):{start:Vec3, end:Vec3} {
    if (!horizontalFirst && Math.abs(a.z - b.z) > 1e-5)
      return a.z < b.z ? {start: a, end: b} : {start: b, end: a};
    if (Math.abs(a.x - b.x) > 1e-5) return a.x < b.x ? {start: a, end: b} : {start: b, end: a};
    return a.y <= b.y ? {start: a, end: b} : {start: b, end: a};
  }

  internal static function classifyJointConnection(a:RoofMemberRole, b:RoofMemberRole):RoofConnectionKind {
    if (a == RidgeBeam && b == RidgeBeam) return RidgeToRidge;
    if ((a == RidgeBeam && b == HipRafter) || (a == HipRafter && b == RidgeBeam)) return HipToRidge;
    if ((a == RidgeBeam && b == ValleyRafter) || (a == ValleyRafter && b == RidgeBeam)) return ValleyToRidge;
    if ((a == HipRafter && b == ValleyRafter) || (a == ValleyRafter && b == HipRafter)) return ValleyToHip;
    return HipToHip;
  }

  internal static function perimeterEndCut(face:RoofFaceNode, current:RoofFaceEdgeRef,
      adjacent:RoofFaceEdgeRef):EndCut {
    final du1 = current.end.u - current.start.u;
    final dv1 = current.end.v - current.start.v;
    final du2 = adjacent.end.u - adjacent.start.u;
    final dv2 = adjacent.end.v - adjacent.start.v;
    final l1 = Math.sqrt(du1 * du1 + dv1 * dv1);
    final l2 = Math.sqrt(du2 * du2 + dv2 * dv2);
    if (l1 < 1e-6 || l2 < 1e-6) return EndCut.SQUARE;
    final cosA = Math.max(-1.0, Math.min(1.0, Math.abs((du1 * du2 + dv1 * dv2) / (l1 * l2))));
    final offSquare = Math.abs(90.0 - Math.acos(cosA) * 180 / Math.PI);
    if (offSquare < 0.5) return EndCut.SQUARE;
    if (adjacent.role == Hip || adjacent.role == Valley) return EndCut(CompoundBevel, face.pitchDeg, offSquare);
    return EndCut(Mitre, 0, offSquare);
  }

  /** Compute all uphill scanline intersections of `u` with `face.edges`, sorted by ascending `v`. */
  internal static function scanFaceAtU(face:RoofFaceNode, u:Float):Array<ScanHit> {
    final hits:Array<ScanHit> = [];
    for (ref in face.edges) {
      final u1 = ref.start.u;
      final u2 = ref.end.u;
      if ((u1 <= u && u2 > u) || (u2 <= u && u1 > u)) {
        final t = (u - u1) / (u2 - u1);
        final v = ref.start.v + t * (ref.end.v - ref.start.v);
        hits.push(ScanHit(v, ref));
      }
    }
    hits.sort((a, b) -> std.Comparison.compare(a.v, b.v));
    return hits;
  }

  /** Minimum perpendicular distance from `(u, v)` to any boundary edge of `face`. */
  internal static function minEdgeDistance(face:RoofFaceNode, u:Float, v:Float):Float {
    final poly = face.localPolygon;
    var best = Math.POSITIVE_INFINITY;
    for (i in 0...poly.length) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final du = b.u - a.u;
      final dv = b.v - a.v;
      final lenSq = du * du + dv * dv;
      if (lenSq < 1e-12) continue;
      final t = (((u - a.u) * du + (v - a.v) * dv) / lenSq).clamp(0.0, 1.0);
      final cu = a.u + t * du;
      final cv = a.v + t * dv;
      best = Math.min(best, Math.sqrt((u - cu) * (u - cu) + (v - cv) * (v - cv)));
    }
    return best;
  }

  /** Point-in-polygon check in face-local `(u, v)` coordinates with small inclusive boundary tolerance. */
  internal static function pointInLocalPolygon(face:RoofFaceNode, u:Float, v:Float, tol:Float = 1e-4):Bool {
    final poly = face.localPolygon;
    // Check edge proximity first so boundary points count as inside.
    for (i in 0...poly.length) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final du = b.u - a.u;
      final dv = b.v - a.v;
      final lenSq = du * du + dv * dv;
      if (lenSq < 1e-12) continue;
      final t = (((u - a.u) * du + (v - a.v) * dv) / lenSq).clamp(0.0, 1.0);
      final cu = a.u + t * du;
      final cv = a.v + t * dv;
      if (Math.sqrt((u - cu) * (u - cu) + (v - cv) * (v - cv)) <= tol) return true;
    }
    var inside = false;
    var a = poly[poly.length - 1];
    for (b in poly) {
      if ((a.v > v) != (b.v > v) && u < a.u + (v - a.v) * (b.u - a.u) / (b.v - a.v)) inside = !inside;
      a = b;
    }
    return inside;
  }

  internal static function rafterEndCut(face:RoofFaceNode, edgeRef:RoofFaceEdgeRef):EndCut {
    if (face.isFlat()) return EndCut.SQUARE;
    return switch edgeRef.role {
      case Hip | Valley:
        final du = edgeRef.end.u - edgeRef.start.u;
        final dv = edgeRef.end.v - edgeRef.start.v;
        final cheekDeg = Math.atan2(Math.abs(dv), Math.abs(du)) * 180 / Math.PI;
        EndCut(CompoundBevel, face.pitchDeg, cheekDeg);
      case Ridge | Eave | HighEave:
        EndCut(Plumb, face.pitchDeg, 0);
      case Rake | Seam:
        EndCut.SQUARE;
    };
  }

  internal static function rafterEdgeConnectionKind(role:RoofEdgeRole):RoofConnectionKind return switch role {
    case Hip: JackToHip;
    case Valley: JackToValley;
    case Ridge: RafterToRidge;
    case Eave: RafterToEave;
    case HighEave: RafterToHighEave;
    case Rake: RafterToRake;
    case Seam: RafterToSeam;
  };

  internal static function findCoveringSpan(hits:Array<ScanHit>, lowV:Float, highV:Float):Null<{lo:ScanHit,
    hi:ScanHit}> {
    var k = 0;
    while (k + 1 < hits.length) {
      final lo = hits[k], hi = hits[k + 1];
      if (lo.v <= lowV + 1e-4 && hi.v >= highV - 1e-4) return {lo: lo, hi: hi};
      k += 2;
    }
    return null;
  }
}
