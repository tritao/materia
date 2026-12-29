package materia.toolpath.motion;

import NativeKitScene;

import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterSegment;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;

/** A tool's shape as scene geometry: its cutter profile revolved about the tool axis. */
class CutterGeometry {
  static inline final SIDES = 32;
  /** Pieces each profile arc is drawn with. */
  static inline final ARC_STEPS = 8;
  /** Steel grey, as RGBA bytes in vertex order. */
  static final STEEL:ReadonlyArray<Int> = [0x9E, 0xA3, 0xA8, 0xFF];

  /**
   * `profile` in the tool's frame (metres, tip at the origin, axis along +Z). `place` maps a point of
   * that frame into the geometry's frame and `turn` maps a direction.
   */
  public static function revolved(profile:CutterProfile,
      place:(Float, Float, Float) -> Array<Float>,
      turn:(Float, Float, Float) -> Array<Float>):GeometryData {
    // The half-section from the tip up its side, closed across the top back to the axis.
    final section:Array<{r:Float, z:Float}> = [{r: 0.0, z: 0.0}];
    for (segment in profile.segments) {
      switch segment {
        case Line(_, _, r1, z1, _):
          section.push({r: r1, z: z1});
        case Arc(cr, cz, r0, z0, r1, z1, _):
          final from = Math.atan2(z0 - cz, r0 - cr);
          final to = Math.atan2(z1 - cz, r1 - cr);
          final radius = Math.sqrt((r0 - cr) * (r0 - cr) + (z0 - cz) * (z0 - cz));
          // The minor arc: unwrap the sweep into (-pi, pi].
          var sweep = to - from;
          while (sweep > Math.PI) sweep -= 2 * Math.PI;
          while (sweep <= -Math.PI) sweep += 2 * Math.PI;
          for (step in 1...ARC_STEPS + 1) {
            final angle = from + sweep * step / ARC_STEPS;
            section.push({r: cr + radius * Math.cos(angle), z: cz + radius * Math.sin(angle)});
          }
      }
    }
    section.push({r: 0.0, z: profile.height()});
    return sectionGeometry(section, place, turn);
  }

  /** Display mesh for an ordered, optionally open radial/axial section. */
  public static function sectionGeometry(section:Array<{r:Float, z:Float}>,
      place:(Float, Float, Float) -> Array<Float>,
      turn:(Float, Float, Float) -> Array<Float>,
      sides:Int = SIDES):GeometryData {
    // Each section edge has its own normals; no smoothing across physical corners.
    final bands = [for (index in 0...section.length - 1) if (Math.abs(section[index].r
      - section[index + 1].r) + Math.abs(section[index].z - section[index + 1].z) > 1e-12) index];
    final vertices = bands.length * (sides + 1) * 2, triangles = bands.length * sides * 2;
    final positions = Bytes.alloc(vertices * 12), normals = Bytes.alloc(vertices * 12);
    final colors = Bytes.alloc(vertices * 4), indices = Bytes.alloc(triangles * 12);
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    var vertex = 0, triangle = 0;
    for (band in bands) {
      final a = section[band], b = section[band + 1];
      // Outward normal of the edge in the (r, z) half-plane.
      final dr = b.r - a.r, dz = b.z - a.z, size = Math.sqrt(dr * dr + dz * dz);
      final nr = dz / size, nz = -dr / size;
      final first = vertex;
      for (side in 0...sides + 1) {
        final angle = 2 * Math.PI * side / sides, c = Math.cos(angle), s = Math.sin(angle);
        final normal = turn(nr * c, nr * s, nz);
        for (end in [a, b]) {
          final point = place(end.r * c, end.r * s, end.z);
          for (axis in 0...3) {
            positions.setFloat(vertex * 12 + axis * 4, point[axis]);
            normals.setFloat(vertex * 12 + axis * 4, normal[axis]);
            low[axis] = Math.min(low[axis], point[axis]);
            high[axis] = Math.max(high[axis], point[axis]);
          }
          for (channel in 0...4) colors.set(vertex * 4 + channel, STEEL[channel]);
          vertex++;
        }
      }
      for (side in 0...sides) {
        final lower = first + side * 2, next = first + side * 2 + 2;
        for (corner in [lower, next, lower + 1, lower + 1, next, next + 1]) {
          indices.setInt32(triangle * 4, corner);
          triangle++;
        }
      }
    }
    final geometry = GeometryData();
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, vertices, 12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, vertices, 12);
    geometry.addStream(NksceneVertexSemantic.Color0, NksceneVertexFormat.Unorm8x4, colors, vertices, 4);
    geometry.setIndexBuffer(indices, triangles * 3);
    geometry.setBounds(low[0], low[1], low[2], high[0], high[1], high[2]);
    return geometry;
  }
}
