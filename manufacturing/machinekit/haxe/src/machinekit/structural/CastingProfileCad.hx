package machinekit.structural;

import cadkit.modeling.Curve;
import cadkit.modeling.Part;
import cadkit.modeling.Scope;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.sheetmetal.Segment;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingProfiles;
import spatialkit.Vec2;

/** Shared exact source/panel boundary. Drawings use these same line/arc records. */
class CastingProfileCad {
  public static function segment(record:CastingSegment):Segment {
    var center = record.center;
    return center == null ? Segment.line(new Vec2(record.start.x, record.start.y),
      new Vec2(record.end.x, record.end.y)) : Segment.arc(new Vec2(center.x, center.y),
      CastingProfiles.distance(center, record.start),
      Math.atan2(record.start.y - center.y, record.start.x - center.x),
      record.sweep);
  }

  public static function wire(profile:Array<CastingSegment>):Curve {
    CastingProfileGeometry.validate(profile);
    return Scope.run(scope -> {
      var edges:Array<Curve> = [];
      for (index => record in profile) {
        var curve = segment(record),
          start = new Vector(curve.start.x, curve.start.y),
          end = new Vector(curve.end.x,
            curve.end.y);
        var midpoint = curve.point(0.5);
        // Named by place in the authored contour, so the faces extruded from it are strong.
        edges.push(scope.own(Curve.named(curve.isLine() ? Curve.line(start, end) : Curve.arc(start,
          new Vector(midpoint.x, midpoint.y),
          end), 'boundary-segment-${index + 1}')));
      }
      return scope.own(Curve.wire(edges));
    });
  }

  static function profileEdges(profile:Array<CastingSegment>):Array<ProfileEdge> {
    CastingProfileGeometry.validate(profile);
    return [for (index => record in profile) {
      var start = new Vector(record.start.x, record.start.y),
        end = new Vector(record.end.x, record.end.y),
        center = record.center;
      ProfileEdge.Named('boundary-segment-${index + 1}', center == null ? ProfileEdge.Straight(start,
        end) : {var from = Math.atan2(record.start.y - center.y, record.start.x - center.x);
      ProfileEdge.Arc(new Vector(center.x, center.y), CastingProfiles.distance(center, record.start), from,
        from + record.sweep, record.sweep < 0);
      });
    }];
  }

  public static function drafted(sections:materia.casting.CastingDraftSections.DraftedCastingSections):Part {
    return machinekit.component.PartRecordings.evaluate(b -> {
      var inner = b.profile(profileEdges(sections.inner), cadkit.modeling.Plane.XY());
      var top = b.profile(profileEdges(sections.opening),
        new cadkit.modeling.Plane(new Vector(0, 0, sections.depth), Vector.X(), Vector.Z()));
      return b.placeFrame(b.loft([inner, top], true), sections.pose);
    });
  }

  public static function prism(profile:Array<CastingSegment>, z0:Float, z1:Float):Part {
    if (!Math.isFinite(z0 + z1) || z1 <= z0) throw "Invalid casting profile extrusion";
    return Scope.run(scope -> {
      var boundary = scope.own(wire(profile)), face = scope.own(Sketch.face(boundary));
      var body = scope.own(face.extrude(z1 - z0));
      return scope.own(body.translated(new Vector(0, 0, z0)));
    });
  }

  /** What `prism` builds, recorded in `b`: the profile's edges named `boundary-segment-<k>`, extruded from z0 to z1. */
  public static function recordPrism(b:cadkit.parametric.recording.DocumentBuilder, profile:Array<CastingSegment>,
      z0:Float,
      z1:Float):cadkit.parametric.Feature {
    if (!Math.isFinite(z0 + z1) || z1 <= z0) throw "Invalid casting profile extrusion";
    var plane = new cadkit.modeling.Plane(new Vector(0, 0, z0), Vector.X(), Vector.Z());
    return b.extrude(b.profile(profileEdges(profile), plane), z1 - z0);
  }
}
