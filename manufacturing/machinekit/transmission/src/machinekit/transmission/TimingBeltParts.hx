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
      var value = corners[index] * scale, axis = index % 3;
      positions.setFloat(index * 4, value);
      normals.setFloat(index * 4, directions[index]);
      if (value < minimum[axis]) minimum[axis] = value;
      if (value > maximum[axis]) maximum[axis] = value;
    }
    var quads = (vertexCount / 4).toInt();
    indexCount = quads * 6;
    indices = Bytes.alloc(indexCount * 4);
    var order = [0, 1, 2, 0, 2, 3];
    for (quad in 0...quads) {
      for (corner in 0...6) indices.setInt32((quad * 6 + corner) * 4, quad * 4 + order[corner]);
    }
  }
}

/** A stretch of the belt its teeth pass through rigidly: a strand they slide along or a wrap they turn round. */
private class BeltStretch {
  /** Pitch-line distance from the belt's start to this stretch's. */
  public final start:Float;
  public final length:Float;
  /** The wrap's radius, positive when it turns counter-clockwise; 0 for a strand. */
  public final turn:Float;
  /** Where a strand starts, or a wrap's centre. */
  public final x:Float;
  public final y:Float;
  /** The strand's direction, or where the belt meets the wrap, as an angle. */
  public final angle:Float;
  /** The teeth it always holds: as phase advances, it holds one more some of the time. */
  public var teeth:Int = 0;
  /** The placements of its strip of `teeth`, which is absent when there are none, and of the one more. */
  public var strip:Null<BeltPlacement> = null;
  public var extra:Null<BeltPlacement> = null;

  public function new(start:Float, length:Float, turn:Float, x:Float, y:Float, angle:Float) {
    this.start = start;
    this.length = length;
    this.turn = turn;
    this.x = x;
    this.y = y;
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

  final belt:TimingBelt;
  final toothSide:Int;
  final thickness:Float;
  final scale:Float;
  /** The pitch that fits a whole number of teeth to the route. */
  final pitch:Float;
  final stretches:Array<BeltStretch> = [];
  var corners:Array<Float> = [];
  var directions:Array<Float> = [];

  public function new(belt:TimingBelt, toothSide:Int, thickness:Float, scale:Float) {
    if (toothSide != 1 && toothSide != -1) throw "Invalid belt tooth side";
    if (!Math.isFinite(thickness) || thickness <= 0.0) throw "Invalid belt mesh thickness";
    if (belt.teeth > 200000) throw "Belt display mesh has too many teeth";
    this.belt = belt;
    this.toothSide = toothSide;
    this.thickness = thickness;
    this.scale = scale;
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
    var travelled = (phase / belt.pitch - Math.floor(phase / belt.pitch)) * pitch;
    for (stretch in stretches) {
      // How far along the stretch its first tooth's middle is.
      var turns = (travelled + pitch / 2 - stretch.start) / pitch;
      var first = (turns - Math.floor(turns)) * pitch;
      place(stretch, stretch.strip, first);
      var last = first + stretch.teeth * pitch;
      place(stretch, stretch.extra, last < stretch.length ? last : last - pitch);
    }
  }

  function place(stretch:BeltStretch, placement:Null<BeltPlacement>, distance:Float):Void {
    if (placement == null) return;
    if (stretch.turn == 0.0) {
      var cos = Math.cos(stretch.angle), sin = Math.sin(stretch.angle);
      placement.assign((stretch.x + cos * distance) * scale, (stretch.y + sin * distance) * scale, cos, sin);
    } else {
      var angle = stretch.angle + distance / stretch.turn;
      placement.assign(stretch.x * scale, stretch.y * scale, Math.cos(angle), Math.sin(angle));
    }
  }

  function layOut():Void {
    var strands = belt.strands(), wraps = belt.wraps(), start = 0.0;
    for (index in 0...strands.length) {
      var strand = strands[index];
      add(new BeltStretch(start, strand.length, 0.0, strand.startX, strand.startY, Math.atan2(strand.dy, strand.dx)));
      start += strand.length;
      var next = (index + 1) % wraps.length, wrap = wraps[next];
      var arc = wrap.radius * belt.sweeps[next];
      add(new BeltStretch(start, arc, wrap.side * wrap.radius, wrap.x, wrap.y, belt.arrivals[next]));
      start += arc;
    }
  }

  function add(stretch:BeltStretch):Void if (stretch.length > 1e-8) stretches.push(stretch);

  function band():Void {
    for (stretch in stretches) {
      var facets = stretch.turn == 0.0 ? 1 : Math.ceil(stretch.length / Math.abs(stretch.turn) / FACET);
      var cos = Math.cos(stretch.angle), sin = Math.sin(stretch.angle);
      for (facet in 0...facets) {
        var from = stretch.length * facet / facets, to = stretch.length * (facet + 1) / facets;
        prism([for (corner in [[from, BACK], [to, BACK], [to, ROOT], [from, ROOT]]) {
          var local = point(stretch.turn, corner[0], corner[1]);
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
    meshes.push(new BeltPartMesh(corners, directions, scale));
    corners = [];
    directions = [];
    var placement = new BeltPlacement();
    placements.push(placement);
    return placement;
  }

  /**
   * The point `distance` along a stretch and `depth` thicknesses towards the tooth side, in the stretch's own frame: a
   * strand runs from the origin along +X, and a wrap from the +X axis round the origin.
   */
  function point(turn:Float, distance:Float, depth:Float):Array<Float> {
    var offset = depth * thickness * toothSide;
    if (turn == 0.0) return [distance, offset];
    var angle = distance / turn, radius = Math.abs(turn) - (turn > 0.0 ? offset : -offset);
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
        var a = outline[toothSide == 1 ? edge : (edge + 1) % 4], b = outline[toothSide == 1 ? (edge + 1) % 4 : edge];
        var ux = b[0] - a[0], uy = b[1] - a[1], length = Math.sqrt(ux * ux + uy * uy);
        if (length > 0.0) quad([a, b, b, a], [0.0, 0.0, belt.width, belt.width], uy / length, -ux / length, 0.0);
      }
    }
    var ring = toothSide == 1 ? outline : [for (index in 0...4) outline[3 - index]];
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
