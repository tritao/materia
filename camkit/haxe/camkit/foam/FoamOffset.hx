package camkit.foam;

import cadkit.PlanarRegion;
import cadkit.modeling.Curve;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;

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
      return new FoamProfile(profile.segments);
    }
    var region = regionOf(profile);
    var offset:PlanarRegion;
    try {
      offset = region.offset(distance * 1000);
      region.close();
    } catch (error:Exception) {
      region.close();
      throw error;
    }
    try {
      var result = FoamProfile.fromRegion(offset, profile.station, chordTolerance, maxSegments);
      if (profile.signedArea * result.signedArea < 0) result = result.reversed();
      offset.close();
      return result;
    } catch (error:Exception) {
      offset.close();
      throw error;
    }
  }

  static function vector(p:Vec3):Vector return new Vector(p.x * 1000, p.y * 1000, 0);

  static function regionOf(profile:FoamProfile):PlanarRegion {
    var pieces:Array<Curve> = [];
    try {
      for (segment in profile.segments) {
        var length = GeometryTools.length(segment);
        switch segment {
          case Line(a, b): pieces.push(Curve.line(vector(a), vector(b)));
          case Arc(_, _, _, sweep):
            // A three-point arc cannot encode coincident full-circle ends.
            var count = Math.ceil(Math.abs(sweep) / Math.PI);
            for (i in 0...count) {
              var s0 = length * (i / count);
              var s1 = length * ((i + 0.5) / count);
              var s2 = i + 1 == count ? length : length * ((i + 1) / count);
              pieces.push(Curve.arc(vector(GeometryTools.pointAt(segment, s0)),
                vector(GeometryTools.pointAt(segment, s1)), vector(GeometryTools.pointAt(segment, s2))));
            }
          case _: throw "Foam offset needs local lines or arcs";
        }
      }
      var wire = Curve.wire(pieces);
      for (piece in pieces) piece.close();
      pieces = [];
      var face:Sketch;
      try {
        face = Sketch.face(wire);
        wire.close();
      } catch (error:Exception) {
        wire.close();
        throw error;
      }
      try {
        var result = new PlanarRegion(face.shape.cloneShape());
        face.close();
        return result;
      } catch (error:Exception) {
        face.close();
        throw error;
      }
    } catch (error:Exception) {
      for (piece in pieces) piece.close();
      throw error;
    }
  }
}
