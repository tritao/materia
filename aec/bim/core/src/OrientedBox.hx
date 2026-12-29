package materia.bim.core;

import materia.bim.core.RoofSurface.RoofVertex;

/** An oriented structural or framing box tagged with its building storey, semantic kind, and roof flag. */
struct TaggedOrientedBox {
  public final box:OrientedBox;
  public final storey:String;
  public final kind:String;
  public final isRoof:Bool;
}

/** The box around one part, turned with it, in building coordinates. Notches, lips and holes count as solid. */
class OrientedBox {
  /** Unit axes, with half the size of the box along each. */
  public final axes:Array<RoofVertex>;

  public function new(public final id:String, public final centre:RoofVertex, axes:Array<RoofVertex>,
      public final half:Array<Float>) {
    this.axes = axes;
  }

  public static function aligned(id:String, low:Array<Float>, size:Array<Float>):OrientedBox
    return OrientedBox(id, {x: low[0] + size[0] / 2, y: low[1] + size[1] / 2, z: low[2] + size[2] / 2},
      [{x: 1.0, y: 0.0, z: 0.0}, {x: 0.0, y: 1.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}], [for (v in size) v / 2]);

  /** The squared distance to a point, or zero inside. */
  public function square(x:Float, y:Float, z:Float):Float {
    final dx = x - centre.x;
    final dy = y - centre.y;
    final dz = z - centre.z;
    var sum = 0.0;
    for (i in 0...3) {
      final a = axes[i];
      final d = Math.max(0, Math.abs(dx * a.x + dy * a.y + dz * a.z) - half[i]);
      sum += d * d;
    }
    return sum;
  }

  /** Half the size of the upright box around this one. */
  public function reach():RoofVertex {
    var x = 0.0;
    var y = 0.0;
    var z = 0.0;
    for (i in 0...3) {
      x += Math.abs(axes[i].x) * half[i];
      y += Math.abs(axes[i].y) * half[i];
      z += Math.abs(axes[i].z) * half[i];
    }
    return {x: x, y: y, z: z};
  }

  /** The clear opening of each door and window, through the whole wall. */
  public static function openings(building:Building):Array<OrientedBox> return [for (level in building.storeys)
    for (w in level.walls) for (o in w.openings) {
      final low = w.faceDepth(false);
      final depth = low + w.faceDepth(true);
      final base = level.elevation + o.cutBase();
      final height = o.sill + o.height - o.cutBase();
      w.vertical ? aligned(o.id, [w.x - w.faceDepth(true), w.y + o.along, base], [depth, o.width, height])
        : aligned(o.id, [w.x + o.along, w.y - low, base], [o.width, depth, height]);
    }];

  /** The roof panels and the boards that close their edges. Ends cut plumb count as cut square. */
  public static function roofing(building:Building):Array<OrientedBox> return [for (roof in building.roofs)
    for (part in roof.trim) for (face in part.panels.faces) sheet(part.id, face, part.height)];

  /** A flat outline swept straight up. */
  static function sheet(id:String, face:Array<RoofVertex>, height:Float):OrientedBox {
    var nx = 0.0;
    var ny = 0.0;
    var nz = 0.0;
    for (i in 0...face.length) {
      final p = face[i];
      final q = face[(i + 1) % face.length];
      nx += (p.y - q.y) * (p.z + q.z);
      ny += (p.z - q.z) * (p.x + q.x);
      nz += (p.x - q.x) * (p.y + q.y);
    }
    final long = Math.sqrt(nx * nx + ny * ny + nz * nz);
    final flat = Math.sqrt(nx * nx + ny * ny);
    final normal = {x: nx / long, y: ny / long, z: nz / long};
    // The level direction in the sheet. Any does for a flat one, and most outlines follow the axes.
    final level = flat < 1e-6 * long ? {x: 1.0, y: 0.0, z: 0.0} : {x: -ny / flat, y: nx / flat, z: 0.0};
    final up = {
      x: normal.y * level.z - normal.z * level.y,
      y: normal.z * level.x - normal.x * level.z,
      z: normal.x * level.y - normal.y * level.x
    };
    final axes = [level, up, normal];
    final half:Array<Float> = [];
    var x = 0.0;
    var y = 0.0;
    var z = 0.0;
    for (a in axes) {
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      for (p in face) {
        for (rise in [0.0, height]) {
          final at = p.x * a.x + p.y * a.y + (p.z + rise) * a.z;
          low = Math.min(low, at);
          high = Math.max(high, at);
        }
      }
      final middle = (low + high) / 2;
      half.push((high - low) / 2);
      x += a.x * middle;
      y += a.y * middle;
      z += a.z * middle;
    }
    return OrientedBox(id, {x: x, y: y, z: z}, axes, half);
  }
}
