package materia.machine.structural;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingProfiles;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Shared exact source/panel boundary. Drawings use these same line/arc records. */
class CastingProfileCad {
  public static function segment(record:CastingSegment):Segment {
    final center = record.center;
    return center == null ? Segment.line(Vec2(record.start.x, record.start.y),
      Vec2(record.end.x, record.end.y)) : Segment.arc(Vec2(center.x, center.y),
      CastingProfiles.distance(center, record.start),
      Math.atan2(record.start.y - center.y, record.start.x - center.x),
      record.sweep);
  }

  public static function wire(profile:Array<CastingSegment>):Curve {
    CastingProfileGeometry.validate(profile);
    return Scope.run(scope -> {
      final edges:Array<Curve> = [];
      for (index => record in profile) {
        final curve = segment(record),
          start = Vector(curve.start.x, curve.start.y),
          end = Vector(curve.end.x,
            curve.end.y);
        final midpoint = curve.point(0.5);
        // Named by place in the authored contour, so the faces extruded from it are strong.
        edges.push(scope.own(Curve.named(curve.isLine() ? Curve.line(start, end) : Curve.arc(start,
          Vector(midpoint.x, midpoint.y),
          end), 'boundary-segment-${index + 1}')));
      }
      return scope.own(Curve.wire(edges));
    });
  }

  static function profileEdges(profile:Array<CastingSegment>):Array<ProfileEdge> {
    CastingProfileGeometry.validate(profile);
    return [for (index => record in profile) {
      final start = Vector(record.start.x, record.start.y);
      final end = Vector(record.end.x, record.end.y);
      final center = record.center;
      ProfileEdge.Named('boundary-segment-${index + 1}', center == null ? ProfileEdge.Straight(start,
        end) : {final from = Math.atan2(record.start.y - center.y, record.start.x - center.x);
      ProfileEdge.Arc(Vector(center.x, center.y), CastingProfiles.distance(center, record.start), from,
        from + record.sweep, record.sweep < 0);
      });
    }];
  }

  public static function drafted(sections:materia.casting.CastingDraftSections.DraftedCastingSections):Part {
    return materia.machine.component.PartRecordings.evaluate(b -> {
      final inner = b.profile(profileEdges(sections.inner), materia.cad.modeling.Plane.XY());
      final top = b.profile(profileEdges(sections.opening),
        materia.cad.modeling.Plane(Vector(0, 0, sections.depth), Vector.X(), Vector.Z()));
      return b.placeFrame(b.loft([inner, top], true), sections.pose);
    });
  }

  public static function prism(profile:Array<CastingSegment>, z0:Float, z1:Float):Part {
    if (!Math.isFinite(z0 + z1) || z1 <= z0) throw "Invalid casting profile extrusion";
    return Scope.run(scope -> {
      final boundary = scope.own(wire(profile)), face = scope.own(Sketch.face(boundary));
      final body = scope.own(face.extrude(z1 - z0));
      return scope.own(body.translated(Vector(0, 0, z0)));
    });
  }

  /** What `prism` builds, recorded in `b`: the profile's edges named `boundary-segment-<k>`, extruded from z0 to z1. */
  public static function recordPrism(b:materia.cad.parametric.recording.DocumentBuilder, profile:Array<CastingSegment>,
      z0:Float,
      z1:Float):materia.cad.parametric.Feature {
    if (!Math.isFinite(z0 + z1) || z1 <= z0) throw "Invalid casting profile extrusion";
    final plane = materia.cad.modeling.Plane(Vector(0, 0, z0), Vector.X(), Vector.Z());
    return b.extrude(b.profile(profileEdges(profile), plane), z1 - z0);
  }
}
