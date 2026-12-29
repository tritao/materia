package materia.arch;

import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.PolygonPart;

/** Interior sweep from the preceding wall back to the outgoing wall, in world XY. */
class PolygonAngle {
  public final reference:Float;
  public final sweep:Float;
  public final degrees:Float;
  public final reach:Float;

  public function new(room:PolygonRoom, public final wall:PolygonPart) {
    final ring = room.corners;
    var i = 0;
    while (i < ring.length && ring[i].id != wall.start.id) i++;
    final prev = ring[(i + ring.length - 1) % ring.length];
    final dx = prev.x - wall.start.x;
    final dy = prev.y - wall.start.y;
    reference = Math.atan2(dy, dx);
    reach = Math.min(wall.length(), Math.sqrt(dx * dx + dy * dy));
    final sign = PolygonRoom.area(ring) > 0 ? -1 : 1;
    final delta = Math.atan2(wall.uy(), wall.ux()) - reference;
    sweep = delta * sign < 0 ? delta + sign * 2 * Math.PI : delta;
    degrees = Math.abs(sweep) * 180 / Math.PI;
  }

  public function shown():Float return degrees.roundTo(1);
  public function direction(value:Float):Float return reference + (sweep < 0 ? -1 : 1) * value * Math.PI / 180;
}
