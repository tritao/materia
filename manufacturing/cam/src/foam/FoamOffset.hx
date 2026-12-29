package materia.cam.foam;

import materia.cad.PlanarRegion;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;

/** Exact planar compensation at a material station, before tower
    extrapolation. Positive distance grows the retained section. Distances
    are metres; only the CAD boundary converts to millimetres. Offsetting
    can change features and seams: callers must establish correspondence
    on the resulting profiles, not reuse their old segment indices. */
class FoamOffset {
  public static function apply(profile:FoamProfile, distance:Float, chordTolerance:Float = 0.000001,
      maxSegments:Int = 100000):FoamProfile {
    if (!Math.isFinite(distance) || !Math.isFinite(chordTolerance) || chordTolerance <= 0 || maxSegments < 1) {
      throw "Foam offset needs a profile, finite distance and positive tolerance/budget";
    }
    if (distance == 0) {
      if (profile.segments.length > maxSegments) throw "Foam offset segment budget exhausted";
      return FoamProfile(profile.segments);
    }
    final region = regionOf(profile);
    var offset:PlanarRegion;
    {
      defer region.close();
      offset = region.offset(distance * 1000);
    }
    defer offset.close();
    var result = FoamProfile.fromRegion(offset, profile.station, chordTolerance, maxSegments);
    if (profile.signedArea * result.signedArea < 0) result = result.reversed();
    return result;
  }

  static function vector(p:Vec3):Vector return Vector(p.x * 1000, p.y * 1000, 0);

  static function regionOf(profile:FoamProfile):PlanarRegion {
    var pieces:Array<Curve> = [];
    try {
      for (segment in profile.segments) {
        final length = GeometryTools.length(segment);
        switch segment {
          case Line(a, b): pieces.push(Curve.line(vector(a), vector(b)));
          case Arc(_, _, _, sweep):
            // A three-point arc cannot encode coincident full-circle ends.
            final count = Math.ceil(Math.abs(sweep) / Math.PI);
            for (i in 0...count) {
              final s0 = length * (i / count);
              final s1 = length * ((i + 0.5) / count);
              final s2 = i + 1 == count ? length : length * ((i + 1) / count);
              pieces.push(Curve.arc(vector(GeometryTools.pointAt(segment, s0)),
                vector(GeometryTools.pointAt(segment, s1)), vector(GeometryTools.pointAt(segment, s2))));
            }
          case _: throw "Foam offset needs local lines or arcs";
        }
      }
      final wire = Curve.wire(pieces);
      for (piece in pieces) piece.close();
      pieces = [];
      var face:Sketch;
      {
        defer wire.close();
        face = Sketch.face(wire);
      }
      defer face.close();
      final result = PlanarRegion(face.shape.cloneShape());
      return result;
    } catch (error:Exception) {
      for (piece in pieces) piece.close();
      throw error;
    }
  }
}
