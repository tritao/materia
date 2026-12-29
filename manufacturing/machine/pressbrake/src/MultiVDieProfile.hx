package materia.machine.pressbrake;

import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Four independent grooves on a square block. The active face is placed at z=0. */
class MultiVDieProfile {
  final faces:Array<DieGroove>;

  public function new(public final id:String, public final size:Float, grooves:Array<DieGroove>) {
    if (id == null || id == ""
      || !Math.isFinite(size) || !(size > 0)) {
      throw "Four-V die needs an identity and a positive block size";
    }
    if (grooves == null || grooves.length != 4) throw 'Four-V die "$id" needs four grooves';
    faces = grooves.copy();
    for (groove in faces) {
      if (groove == null || !(groove.depth() + groove.vWidth / 2
        < size / 2)) {
        throw 'Four-V die "$id" grooves must leave separate shoulders and a central web';
      }
    }
  }

  public function groove(face:Int):DieGroove {
    if (face < 0 || face >= 4) throw 'Four-V die "$id" has no face $face';
    return faces[face];
  }

  public function collisionSection(maximumError:Float, activeFace:Int = 0):ToolProfilePolygon {
    groove(activeFace);
    final result:Array<ToolProfilePoint> = [];
    for (side in 0...4) {
      final face = (side + activeFace) % 4;
      final points = DieProfile(id + '-face-$face', faces[face], size, size).collisionSection(maximumError).points();
      final angle = side * Math.PI / 2;
      for (i in 2...points.length - 1) {
        final p = points[i];
        final z = p.z + size / 2;
        result.push(ToolProfilePoint(p.y * Math.cos(angle) - z * Math.sin(angle),
          p.y * Math.sin(angle) + z * Math.cos(angle) - size / 2));
      }
    }
    return ToolProfilePolygon(result);
  }
  /** Exact boundary of every groove after placing the selected face at the top datum. */
  public function contactSection(activeFace:Int = 0):WallOutline {
    groove(activeFace);
    final result:Array<Segment> = [];
    for (side in 0...4) {
      final face = (side + activeFace) % 4;
      final angle = side * Math.PI / 2;
      final edges = DieProfile(id + '-face-$face', faces[face], size, size).contactSection().loops()[0];
      for (i in 2...(edges.length - 1)) {
        final edge = edges[i];
        result.push(edge.isLine() ? Segment.line(rotated(edge.start, angle),
          rotated(edge.end, angle)) : Segment.arc(rotated(edge.arcCenter(), angle),
          edge.radius,
          edge.startAngle + angle,
          edge.sweep));
      }
    }
    return WallOutline(result);
  }
  function rotated(point:Vec2, angle:Float):Vec2 {
    final z = point.y + size / 2;
    return Vec2(point.x * Math.cos(angle) - z * Math.sin(angle),
      point.x * Math.sin(angle) + z * Math.cos(angle) - size / 2);
  }
}
