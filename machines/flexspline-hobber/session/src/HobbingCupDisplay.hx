package hobber.session;

import NativeKitScene;
import materia.spatial.LengthUnit;
import materia.toolpath.motion.CutterGeometry;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** Analytical uncut cup wall/end, combined with the actual cut tooth-band mesh.
    Internal joining faces are omitted; handling offsets never mutate RingStock. */
class HobbingCupDisplay {
  public static function body(inner:Float,
      outer:Float, band:Float, height:Float, end:Float, center:Array<Float>):GeometryData {
    final geometry = CutterGeometry.sectionGeometry([
      {r: outer, z: band},
      {r: outer, z: height},
      {r: 0.0, z: height},
      {r: 0.0, z: height - end},
      {r: inner, z: height - end},
      {r: inner, z: band}
    ],
      (x, y, z) -> [
        LengthUnit.mmToMetres(x) - center[0],
        LengthUnit.mmToMetres(y) - center[1],
        LengthUnit.mmToMetres(z) - center[2]
      ],
      (x, y, z) -> [x, y, z],
      256);
    final colors = geometry.stream(NksceneVertexSemantic.Color0);
    if (colors != null) {
      for (i in 0...colors.bytes.length) colors.bytes.set(i, 255);
    }
    return geometry;
  }
  public static function combine(band:GeometryData,
      body:GeometryData, center:Array<Float>, root:Float, bandTop:Float):GeometryData {
    final a = band.vertexCount();
    final b = body.vertexCount();
    final positions = Bytes.alloc((a + b) * 12);
    final normals = Bytes.alloc((a + b) * 12);
    final colors = Bytes.alloc((a + b) * 4);
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    var at = 0;
    for (source in [band, body]) {
      final p = source.stream(NksceneVertexSemantic.Position);
      final n = source.stream(NksceneVertexSemantic.Normal);
      final c = source.stream(NksceneVertexSemantic.Color0);
      if (p == null || n == null) throw "Cup mesh requires positions and normals";
      for (i in 0...source.vertexCount()) {
        var x = p.bytes.getFloat(i * 12);
        var y = p.bytes.getFloat(i * 12 + 4);
        final z = p.bytes.getFloat(i * 12 + 8);
        // The upper band cap begins at the body's outside, not at its bore: remove the buried joining face.
        if (source == band && n.bytes.getFloat(i * 12 + 8) > 0.9
          && Math.abs(LengthUnit.metresToMm(z + center[2]) - bandTop) < 1e-4) {
          final rx = LengthUnit.metresToMm(x + center[0]);
          final ry = LengthUnit.metresToMm(y + center[1]);
          final r = Math.sqrt(rx * rx + ry * ry);
          if (r < root) {
            x = LengthUnit.mmToMetres(rx * root / r) - center[0];
            y = LengthUnit.mmToMetres(ry * root / r) - center[1];
          }
        }
        final point = [x, y, z];
        for (axis in 0...3) {
          positions.setFloat(at * 12 + axis * 4, point[axis]);
          normals.setFloat(at * 12 + axis * 4, n.bytes.getFloat(i * 12 + axis * 4));
          lo[axis] = Math.min(lo[axis], point[axis]);
          hi[axis] = Math.max(hi[axis], point[axis]);
        }
        for (channel in 0...4) {
          colors.set(at * 4 + channel,
            if (c == null)(if (channel == 3) 255 else 200) else c.bytes.get(i * 4 + channel));
        }
        at++;
      }
    }
    final corners:Array<Int> = [];
    for (source in [band, body]) {
      for (t in 0...source.triangleCount()) {
        final local = [for (k in 0...3) source.indexAt(t * 3 + k)];
        final offset = source == body ? a : 0;
        // Omit the band/body joining cap, including whole radial cells beneath the body.
        var buried = source == band;
        for (i in local) {
          final p = source.stream(NksceneVertexSemantic.Position);
          final n = source.stream(NksceneVertexSemantic.Normal);
          if (p == null || n == null) throw "Cup mesh streams absent";
          final rx = LengthUnit.metresToMm(p.bytes.getFloat(i * 12) + center[0]);
          final ry = LengthUnit.metresToMm(p.bytes.getFloat(i * 12 + 4) + center[1]);
          if (n.bytes.getFloat(i * 12 + 8) < 0.9
            || Math.abs(LengthUnit.metresToMm(p.bytes.getFloat(i * 12 + 8) + center[2]) - bandTop)
            > 1e-4 || Math.sqrt(rx * rx + ry * ry) > root + 1e-5) {
            buried = false;
          }
        }
        if (buried) continue;
        final ids = [for (i in local) i + offset];
        final u = [for (k in 0...3) positions.getFloat(ids[1] * 12 + k * 4) - positions.getFloat(ids[0] * 12 + k * 4)];
        final v = [for (k in 0...3) positions.getFloat(ids[2] * 12 + k * 4) - positions.getFloat(ids[0] * 12 + k * 4)];
        final cross = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
        if (cross[0] * cross[0] + cross[1] * cross[1] + cross[2] * cross[2] > 1e-30) {
          for (i in ids) corners.push(i);
        }
      }
    }
    final indices = Bytes.alloc(corners.length * 4);
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    return GeometryData().addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, a + b,
      12).addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, a + b,
      12).addStream(NksceneVertexSemantic.Color0,
      NksceneVertexFormat.Unorm8x4,
      colors,
      a + b,
      4).setIndexBuffer(indices,
      corners.length).setBounds(lo[0],
      lo[1],
      lo[2],
      hi[0],
      hi[1],
      hi[2]);
  }
}
