package machinekit.transmission;

import std.bytes.Bytes;

/** Where a part of a belt is: turned about the belt frame's Z axis, then moved in its plane, in display units. */
class BeltPlacement {
  public private(set) var x:Float = 0.0;
  public private(set) var y:Float = 0.0;
  public private(set) var cos:Float = 1.0;
  public private(set) var sin:Float = 0.0;

  public function new() {}

  @:allow(machinekit.transmission.TimingBeltParts) function assign(x:Float, y:Float, cos:Float, sin:Float):Void {
    this.x = x;
    this.y = y;
    this.cos = cos;
    this.sin = sin;
  }
}

/** The mesh of one part, as packed float3 positions and normals and uint32 triangle indices, in display units. */
class BeltPartMesh {
  public final positions:Bytes;
  public final normals:Bytes;
  public final indices:Bytes;
  public final vertexCount:Int;
  public final indexCount:Int;
  public final minimum:Array<Float> = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
  public final maximum:Array<Float> = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];

  /** `corners` and `directions` hold three numbers for each corner of a run of quads. */
  @:allow(machinekit.transmission.TimingBeltParts) function new(corners:Array<Float>,
      directions:Array<Float>, scale:Float) {
    vertexCount = (corners.length / 3).toInt();
    positions = Bytes.alloc(corners.length * 4);
    normals = Bytes.alloc(corners.length * 4);
    for (index in 0...corners.length) {
      final value = corners[index] * scale;
      final axis = index % 3;
      positions.setFloat(index * 4, value);
      normals.setFloat(index * 4, directions[index]);
      if (value < minimum[axis]) minimum[axis] = value;
      if (value > maximum[axis]) maximum[axis] = value;
    }
    final quads = (vertexCount / 4).toInt();
    indexCount = quads * 6;
    indices = Bytes.alloc(indexCount * 4);
    final order = [0, 1, 2, 0, 2, 3];
    for (quad in 0...quads) {
      for (corner in 0...6) indices.setInt32((quad * 6 + corner) * 4, quad * 4 + order[corner]);
    }
  }
}

/** A stretch of the belt its teeth pass through rigidly: a strand they slide along or a wrap they turn round. */
private class BeltStretch {
  /** Pitch-line distance from the belt's start to this stretch's. */
  public final start:Float;
  /** The wrap's radius, positive when it turns counter-clockwise; 0 for a strand. */
  public final turn:Float;
  /** Where a strand starts, or a wrap's centre. */
  public final x:Float;
  /** The strand's direction, or where the belt meets the wrap, as an angle. */
  public final angle:Float;
  /** The teeth it always holds: as phase advances, it holds one more some of the time. */
  public var teeth:Int = 0;
  /** The placements of its strip of `teeth`, which is absent when there are none, and of the one more. */
  public var strip:Null<BeltPlacement> = null;
  public var extra:Null<BeltPlacement> = null;

  public function new(start:Float, public final length:Float, turn:Float, x:Float, public final y:Float, angle:Float) {
    this.start = start;
    this.turn = turn;
    this.x = x;
    this.angle = angle;
  }
}

/**
 * A belt on a fixed route as rigid parts, so that running it moves parts and rebuilds nothing: the band without its
 * teeth, which stays, then for each strand and each wrap a strip of the teeth that are always on it and one more tooth.
 * Teeth leave one stretch as they enter the next, so the strip moves by less than a pitch and starts over; the one more
 * tooth fills the end of the stretch when a tooth is there and lies in the strip's last one otherwise.
 *
 * The tooth profile, faces and phase are those of `TimingBeltMesh`.
 */
class TimingBeltParts {
  /** The parts, in the belt's frame once placed. */
  public final meshes:Array<BeltPartMesh> = [];
  /** Where each part is, by its index in `meshes`; `moveTo` updates them in place. */
  public final placements:Array<BeltPlacement> = [];

  static inline final BACK:Float = -0.35;
  static inline final ROOT:Float = 0.1;
  static inline final TIP:Float = 0.65;
  /** Largest turn a face of the band spans round a wrap, in radians. */
  static inline final FACET:Float = 0.1;

  /** The pitch that fits a whole number of teeth to the route. */
  final pitch:Float;
  final stretches:Array<BeltStretch> = [];
  var corners:Array<Float> = [];
  var directions:Array<Float> = [];

  public function new(final belt:TimingBelt, final toothSide:Int, final thickness:Float, final scale:Float) {
    if (toothSide != 1 && toothSide != -1) throw "Invalid belt tooth side";
    if (!Math.isFinite(thickness) || thickness <= 0.0) throw "Invalid belt mesh thickness";
    if (belt.teeth > 200000) throw "Belt display mesh has too many teeth";
    pitch = belt.length / belt.teeth;
    layOut();
    band();
    for (stretch in stretches) {
      stretch.teeth = Math.ceil(stretch.length / pitch) - 1;
      if (stretch.teeth > 0) stretch.strip = teeth(stretch, stretch.teeth);
      stretch.extra = teeth(stretch, 1);
    }
    moveTo(0.0);
  }

  /** Places the parts for a belt that has travelled `phase` millimetres. */
  public function moveTo(phase:Float):Void {
    if (!Math.isFinite(phase)) throw "Invalid belt mesh phase";
    final travelled = (phase / belt.pitch - Math.floor(phase / belt.pitch)) * pitch;
    for (stretch in stretches) {
      // How far along the stretch its first tooth's middle is.
      final turns = (travelled + pitch / 2 - stretch.start) / pitch;
      final first = (turns - Math.floor(turns)) * pitch;
      place(stretch, stretch.strip, first);
      final last = first + stretch.teeth * pitch;
      place(stretch, stretch.extra, last < stretch.length ? last : last - pitch);
    }
  }

  function place(stretch:BeltStretch, placement:Null<BeltPlacement>, distance:Float):Void {
    if (placement == null) return;
    if (stretch.turn == 0.0) {
      final cos = Math.cos(stretch.angle);
      final sin = Math.sin(stretch.angle);
      placement.assign((stretch.x + cos * distance) * scale, (stretch.y + sin * distance) * scale, cos, sin);
    } else {
      final angle = stretch.angle + distance / stretch.turn;
      placement.assign(stretch.x * scale, stretch.y * scale, Math.cos(angle), Math.sin(angle));
    }
  }

  function layOut():Void {
    final strands = belt.strands();
    final wraps = belt.wraps();
    var start = 0.0;
    for (index in 0...strands.length) {
      final strand = strands[index];
      add(BeltStretch(start, strand.length, 0.0, strand.startX, strand.startY, Math.atan2(strand.dy, strand.dx)));
      start += strand.length;
      final next = (index + 1) % wraps.length;
      final wrap = wraps[next];
      final arc = wrap.radius * belt.sweeps[next];
      add(BeltStretch(start, arc, wrap.side * wrap.radius, wrap.x, wrap.y, belt.arrivals[next]));
      start += arc;
    }
  }

  function add(stretch:BeltStretch):Void if (stretch.length > 1e-8) stretches.push(stretch);

  function band():Void {
    for (stretch in stretches) {
      final facets = stretch.turn == 0.0 ? 1 : Math.ceil(stretch.length / Math.abs(stretch.turn) / FACET);
      final cos = Math.cos(stretch.angle);
      final sin = Math.sin(stretch.angle);
      for (facet in 0...facets) {
        final from = stretch.length * facet / facets;
        final to = stretch.length * (facet + 1) / facets;
        prism([for (corner in [[from, BACK], [to, BACK], [to, ROOT], [from, ROOT]]) {
          final local = point(stretch.turn, corner[0], corner[1]);
          [stretch.x + local[0] * cos - local[1] * sin, stretch.y + local[0] * sin + local[1] * cos];
        }], false);
      }
    }
    finish();
  }

  /** The mesh of `count` teeth, the first one's middle at the start of a stretch like this one, and its placement. */
  function teeth(stretch:BeltStretch, count:Int):BeltPlacement {
    for (tooth in 0...count) {
      prism([
        for (corner in [[-0.3, ROOT], [0.3, ROOT], [0.15, TIP], [-0.15, TIP]])
          point(stretch.turn, (tooth + corner[0]) * pitch, corner[1])
      ], true);
    }
    return finish();
  }

  function finish():BeltPlacement {
    meshes.push(BeltPartMesh(corners, directions, scale));
    corners = [];
    directions = [];
    final placement = BeltPlacement();
    placements.push(placement);
    return placement;
  }

  /**
   * The point `distance` along a stretch and `depth` thicknesses towards the tooth side, in the stretch's own frame: a
   * strand runs from the origin along +X, and a wrap from the +X axis round the origin.
   */
  function point(turn:Float, distance:Float, depth:Float):Array<Float> {
    final offset = depth * thickness * toothSide;
    if (turn == 0.0) return [distance, offset];
    final angle = distance / turn;
    final radius = Math.abs(turn) - (turn > 0.0 ? offset : -offset);
    return [radius * Math.cos(angle), radius * Math.sin(angle)];
  }

  /**
   * A quadrilateral across the belt's width: its first edge is on the back. A tooth has walls on its other edges, since
   * its root lies on the band; the band has them on its back and its tooth side, since its ends meet the next face's.
   */
  function prism(outline:Array<Array<Float>>, tooth:Bool):Void {
    for (edge in 0...4) {
      if (tooth ? edge != 0 : edge % 2 == 0) {
        // Seen from +Z the outline runs counter-clockwise, or clockwise when the teeth are on the right of travel.
        final a = outline[toothSide == 1 ? edge : (edge + 1) % 4];
        final b = outline[toothSide == 1 ? (edge + 1) % 4 : edge];
        final ux = b[0] - a[0];
        final uy = b[1] - a[1];
        final length = Math.sqrt(ux * ux + uy * uy);
        if (length > 0.0) quad([a, b, b, a], [0.0, 0.0, belt.width, belt.width], uy / length, -ux / length, 0.0);
      }
    }
    final ring = toothSide == 1 ? outline : [for (index in 0...4) outline[3 - index]];
    quad(ring, [for (_ in 0...4) belt.width], 0.0, 0.0, 1.0);
    quad([for (index in 0...4) ring[3 - index]], [for (_ in 0...4) 0.0], 0.0, 0.0, -1.0);
  }

  function quad(outline:Array<Array<Float>>, heights:Array<Float>, nx:Float, ny:Float, nz:Float):Void {
    for (corner in 0...4) {
      for (value in [outline[corner][0], outline[corner][1], heights[corner]]) corners.push(value);
      for (value in [nx, ny, nz]) directions.push(value);
    }
  }
}
