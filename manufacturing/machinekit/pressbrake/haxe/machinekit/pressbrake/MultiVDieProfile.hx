package machinekit.pressbrake;

import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.WallOutline;
import spatialkit.Vec2;

/** Four independent grooves on a square block. The active face is placed at z=0. */
class MultiVDieProfile {
  public final id:String;
  public final size:Float;
  final faces:Array<DieGroove>;

  public function new(id:String, size:Float, grooves:Array<DieGroove>) {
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
    this.id = id;
    this.size = size;
  }

  public function groove(face:Int):DieGroove {
    if (face < 0 || face >= 4) throw 'Four-V die "$id" has no face $face';
    return faces[face];
  }

  public function collisionSection(maximumError:Float, activeFace:Int = 0):ToolProfilePolygon {
    groove(activeFace);
    var result:Array<ToolProfilePoint> = [];
    for (side in 0...4) {
      var face = (side + activeFace) % 4;
      var points = new DieProfile(id + '-face-$face', faces[face], size, size).collisionSection(maximumError).points();
      var angle = side * Math.PI / 2;
      for (i in 2...points.length - 1) {
        var p = points[i], z = p.z + size / 2;
        result.push(new ToolProfilePoint(p.y * Math.cos(angle) - z * Math.sin(angle),
          p.y * Math.sin(angle) + z * Math.cos(angle) - size / 2));
      }
    }
    return new ToolProfilePolygon(result);
  }
  /** Exact boundary of every groove after placing the selected face at the top datum. */
  public function contactSection(activeFace:Int = 0):WallOutline {
    groove(activeFace);
    var result:Array<Segment> = [];
    for (side in 0...4) {
      var face = (side + activeFace) % 4, angle = side * Math.PI / 2;
      var edges = new DieProfile(id + '-face-$face', faces[face], size, size).contactSection().loops()[0];
      for (i in 2...(edges.length - 1)) {
        var edge = edges[i];
        result.push(edge.isLine() ? Segment.line(rotated(edge.start, angle),
          rotated(edge.end, angle)) : Segment.arc(rotated(edge.arcCenter(), angle),
          edge.radius,
          edge.startAngle + angle,
          edge.sweep));
      }
    }
    return new WallOutline(result);
  }
  function rotated(point:Vec2, angle:Float):Vec2 {
    var z = point.y + size / 2;
    return new Vec2(point.x * Math.cos(angle) - z * Math.sin(angle),
      point.x * Math.sin(angle) + z * Math.cos(angle) - size / 2);
  }
}
