package materia.machine.process.cnc;

import NativeKitScene;

import materia.machine.process.cnc.StockSimulationSession.StockFixtureBox;
import materia.machine.process.cnc.StockSimulationSession.StockPathSegment;
import materia.spatial.Vec3;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** Retained triangle geometry showing a simulated job's toolpath and clamps, in the object's frame. */
class CamJobToolpathOverlay {
  static inline final CUT = 0x1E88E5FF;
  static inline final RAPID = 0xF4511EFF;
  static inline final CLAMP = 0x78909CFF;
  /** Half the width of a path ribbon, in metres. */
  static inline final HALF_WIDTH = 0.00015;

  /** Two crossed ribbons along each segment, seen from both sides; null without segments. */
  public static function toolpath(segments:Array<StockPathSegment>):Null<GeometryData> {
    final quads:Array<Vec3> = [];
    final colours:Array<Int> = [];
    for (segment in segments) {
      final along = segment.to.sub(segment.from);
      if (!(along.length() > 1e-9)) continue;
      final direction = along.normalized();
      final helper = Math.abs(direction.z) < 0.9 ? Vec3.unitZ() : Vec3.unitX();
      final across = direction.cross(helper).normalized();
      for (side in [across, direction.cross(across)]) {
        final offset = side.scale(HALF_WIDTH);
        final corners = [
          segment.from.sub(offset),
          segment.to.sub(offset),
          segment.to.add(offset),
          segment.from.add(offset)
        ];
        for (corner in corners) quads.push(corner);
        for (index in 0...4) quads.push(corners[3 - index]);
        colours.push(segment.rapid ? RAPID : CUT);
        colours.push(segment.rapid ? RAPID : CUT);
      }
    }
    return build(quads, colours);
  }

  /** A box for each clamp; null without any. */
  public static function fixtures(boxes:Array<StockFixtureBox>):Null<GeometryData> {
    final quads:Array<Vec3> = [];
    final colours:Array<Int> = [];
    for (box in boxes) {
      function at(x:Int, y:Int, z:Int):Vec3 return Vec3(x == 0 ? box.min.x : box.max.x,
        y == 0 ? box.min.y : box.max.y, z == 0 ? box.min.z : box.max.z);
      // Counter-clockwise seen from outside: bottom, top, front, back, left, right.
      final corners = [
        at(0, 0, 0), at(0, 1, 0), at(1, 1, 0), at(1, 0, 0),
        at(0, 0, 1), at(1, 0, 1), at(1, 1, 1), at(0, 1, 1),
        at(0, 0, 0), at(1, 0, 0), at(1, 0, 1), at(0, 0, 1),
        at(1, 1, 0), at(0, 1, 0), at(0, 1, 1), at(1, 1, 1),
        at(0, 1, 0), at(0, 0, 0), at(0, 0, 1), at(0, 1, 1),
        at(1, 0, 0), at(1, 1, 0), at(1, 1, 1), at(1, 0, 1)
      ];
      for (corner in corners) quads.push(corner);
      for (_ in 0...6) colours.push(CLAMP);
    }
    return build(quads, colours);
  }

  /** `quads` holds four corners for each face, and `colours` one 0xRRGGBBAA for each face. */
  static function build(quads:Array<Vec3>, colours:Array<Int>):Null<GeometryData> {
    if (quads.length == 0) return null;
    final positions = Bytes.alloc(quads.length * 12);
    final normals = Bytes.alloc(quads.length * 12);
    final paint = Bytes.alloc(quads.length * 4);
    final indices = Bytes.alloc(colours.length * 24);
    var low = quads[0];
    var high = quads[0];
    for (face in 0...colours.length) {
      final first = face * 4;
      final normal = quads[first + 1].sub(quads[first]).cross(quads[first + 3].sub(quads[first])).normalized();
      final colour = colours[face];
      for (vertex in first...first + 4) {
        final point = quads[vertex];
        low = Vec3(Math.min(low.x, point.x), Math.min(low.y, point.y), Math.min(low.z, point.z));
        high = Vec3(Math.max(high.x, point.x), Math.max(high.y, point.y), Math.max(high.z, point.z));
        positions.setFloat(vertex * 12, point.x);
        positions.setFloat(vertex * 12 + 4, point.y);
        positions.setFloat(vertex * 12 + 8, point.z);
        normals.setFloat(vertex * 12, normal.x);
        normals.setFloat(vertex * 12 + 4, normal.y);
        normals.setFloat(vertex * 12 + 8, normal.z);
        for (channel in 0...4) paint.set(vertex * 4 + channel, (colour >>> (24 - 8 * channel)) & 0xFF);
      }
      final corners = [0, 1, 2, 0, 2, 3];
      for (index in 0...6) indices.setInt32((face * 6 + index) * 4, first + corners[index]);
    }
    final geometry = GeometryData();
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, quads.length, 12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, quads.length, 12);
    geometry.addStream(NksceneVertexSemantic.Color0, NksceneVertexFormat.Unorm8x4, paint, quads.length, 4);
    geometry.setIndexBuffer(indices, colours.length * 6);
    geometry.setBounds(low.x, low.y, low.z, high.x, high.y, high.z);
    return geometry;
  }
}
