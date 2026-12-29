import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.machine.motion.transmission.TimingBeltMesh;
import materia.machine.motion.transmission.TimingBeltParts;
import materia.machine.motion.transmission.TimingBeltProfile;

/** The placed parts of a belt draw what the authored mesh does, at every phase, and moving them rebuilds nothing. */
class TimingBeltPartsTests {
  static inline final SCALE:Float = 0.001;

  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function bucket(x:Float, y:Float):Int return (Math.floor(x) + 5000) * 10000 + Math.floor(y) + 5000;

  /** Points by the millimetre square they lie in. */
  static function indexed(points:Array<Array<Float>>):Map<Int, Array<Array<Float>>> {
    final result:Map<Int, Array<Array<Float>>> = Map();
    for (point in points) {
      final key = bucket(point[0], point[1]);
      final list = result.get(key);
      if (list == null) result.set(key, [point]);
      else list.push(point);
    }
    return result;
  }

  static function near(points:Map<Int, Array<Array<Float>>>, point:Array<Float>, tolerance:Float):Bool {
    for (dx in -1...2) {
      for (dy in -1...2) {
        final list = points.get(bucket(point[0] + dx, point[1] + dy));
        if (list != null) {
          for (other in list) {
            if (Math.abs(other[0] - point[0]) <= tolerance
              && Math.abs(other[1] - point[1]) <= tolerance && Math.abs(other[2] - point[2]) <= 1e-3) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  /** The placed corners of a part, in millimetres, and a check of its winding, normals and bounds. */
  static function placed(parts:TimingBeltParts, part:Int):Array<Array<Float>> {
    final mesh = parts.meshes[part];
    final at = parts.placements[part];
    check(Math.abs(at.cos * at.cos + at.sin * at.sin - 1.0) < 1e-9, "a part is only turned and moved");
    final local = [
      for (vertex in 0...mesh.vertexCount) [for (axis in 0...3) mesh.positions.getFloat((vertex * 3 + axis) * 4)]
    ];
    for (corner in local) {
      for (axis in 0...3) {
        check(corner[axis] >= mesh.minimum[axis] - 1e-7 && corner[axis] <= mesh.maximum[axis] + 1e-7,
          "bounds enclose every corner");
      }
    }
    for (triangle in 0...(mesh.indexCount / 3).toInt()) {
      final index = [for (corner in 0...3) mesh.indices.getInt32((triangle * 3 + corner) * 4)];
      final a = local[index[0]];
      final b = local[index[1]];
      final c = local[index[2]];
      final u = [for (axis in 0...3) b[axis] - a[axis]];
      final v = [for (axis in 0...3) c[axis] - a[axis]];
      final n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
      var along = 0.0;
      for (axis in 0...3) along += n[axis] * mesh.normals.getFloat((index[0] * 3 + axis) * 4);
      check(along > 0.0, "faces wind round their normals");
    }
    return [
      for (corner in local) [
        (corner[0] * at.cos - corner[1] * at.sin + at.x) / SCALE,
        (corner[0] * at.sin + corner[1] * at.cos + at.y) / SCALE,
        corner[2] / SCALE
      ]
    ];
  }

  public static function main():Int {
    for (route in [
      [BeltWrap(0, 0, 10), BeltWrap(200, 0, 10)],
      [BeltWrap(0, 0, 10), BeltWrap(200, 0, 15), BeltWrap(100, 150, 8)],
      [
        BeltWrap(-66, 0, 6, 1),
        BeltWrap(88, -12, 6, -1),
        BeltWrap(100, -90, 6, 1),
        BeltWrap(100, 90, 6, 1),
        BeltWrap(-66, 90, 6, 1)
      ]
    ]) {
      for (side in [
        -1,
        1
      ]) {
        final belt = TimingBelt(TimingBeltProfile.GT2, 9.0, route);
        final parts = TimingBeltParts(belt, side, belt.thickness, SCALE);
        check(parts.meshes.length == parts.placements.length && parts.meshes.length <= 1 + route.length * 4,
          "a belt is a band and at most two parts for each strand and wrap");
        final meshes = parts.meshes.copy();
        final pitch = belt.length / belt.teeth;
        for (phase in [-3.17, 0.0, 0.7, 1.3, 2.0 - 1e-9, 5.17]) {
          parts.moveTo(phase);
          for (index in 0...meshes.length)
            check(parts.meshes[index] == meshes[index], "moving a belt keeps its meshes");
          check(parts.placements[0].x == 0.0 && parts.placements[0].sin == 0.0, "the band stays");
          final teeth:Array<Array<Float>> = [];
          for (part in 1...parts.meshes.length) {
            for (corner in placed(parts, part)) teeth.push(corner);
          }
          final reference = TimingBeltMesh.build(belt, phase, side, belt.thickness);
          final authored = [
            for (index in 0...(reference.positions.length / 3).toInt())
              [for (axis in 0...3) reference.positions[index * 3 + axis]]
          ];
          // A tooth is rigid, so one half on a wrap differs from the authored one bent round it by a little.
          final tolerance = pitch * 0.05;
          final present = indexed(teeth);
          final expected = indexed(authored);
          for (corner in teeth) {
            check(near(expected, corner, tolerance),
              'a tooth lies where the authored mesh has none: $corner at phase $phase, side $side');
          }
          for (tooth in 0...belt.teeth) {
            for (fraction in [0.2, 0.35, 0.65, 0.8]) {
              final point = belt.pointAt((phase / belt.pitch + tooth + fraction) * pitch);
              final offset = belt.thickness * (fraction == 0.35 || fraction == 0.65 ? 0.65 : 0.1) * side;
              for (height in [0.0, belt.width]) {
                check(near(present, [point.x - point.dy * offset, point.y + point.dx * offset, height], tolerance),
                  'tooth $tooth is missing at phase $phase, side $side');
              }
            }
          }
          final band = placed(parts, 0);
          for (corner in band) {
            var nearest = false;
            for (offset in [-0.35, 0.1]) {
              for (stretch in belt.strands()) {
                for (end in [
                  [stretch.startX, stretch.startY],
                  [stretch.endX, stretch.endY]
                ]) {
                  if (Math.abs(end[0] - stretch.dy * offset * belt.thickness * side - corner[0]) < 1e-3
                    && Math.abs(end[1] + stretch.dx * offset * belt.thickness * side - corner[1]) < 1e-3) {
                    nearest = true;
                  }
                }
              }
            }
            for (wrap in route) {
              for (offset in [-0.35, 0.1]) {
                final dx = corner[0] - wrap.x;
                final dy = corner[1] - wrap.y;
                final radius = wrap.radius - offset * belt.thickness * side * wrap.side;
                if (Math.abs(Math.sqrt(dx * dx + dy * dy) - radius) < 1e-3) nearest = true;
              }
            }
            check(nearest, 'the band leaves the route at $corner');
          }
        }
      }
    }
    println("Timing belt parts tests passed");
    return 0;
  }
}
