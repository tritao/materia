package materia.cad.ui;

import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import materia.cad.Mesh;
import materia.cad.modeling.Vector;

private typedef ProjectionBodyMesh = {
  final mesh:Mesh;
  final vertices:Array<Vector>;
  final faceOffset:Int;
  final faceCount:Int;
  final outline:(Int) -> Array<Array<Vector>>;
}

/** Pick on one or more upstream solid meshes. The final part can have different holes and face indices. */
class ProjectionFaces {
  final bodies:Array<ProjectionBodyMesh>;
  public final outline:(Int) -> Array<Array<Vector>>;

  public function new(mesh:Null<Mesh>, scale:Float, outline:(Int) -> Array<Array<Vector>>,
      ?multiBodies:Array<ProjectionBodyMesh>) {
    if (multiBodies != null) {
      bodies = multiBodies;
      this.outline = globalFace -> {
        for (body in bodies) {
          if (globalFace >= body.faceOffset && globalFace < body.faceOffset + body.faceCount)
            return body.outline(globalFace - body.faceOffset);
        }
        return [];
      };
    } else if (mesh != null) {
      bodies = [buildBody(mesh, scale, 0, outline)];
      this.outline = outline;
    } else {
      bodies = [];
      this.outline = outline;
    }
  }

  public static function multi(entries:Array<{
    mesh:Mesh,
    scale:Float,
    faceCount:Int,
    outline:(Int) -> Array<Array<Vector>>
  }>):ProjectionFaces {
    final list:Array<ProjectionBodyMesh> = [];
    var offset = 0;
    for (entry in entries) {
      final count = Math.max(entry.faceCount, entry.mesh.faceRanges.length).toInt();
      list.push(buildBody(entry.mesh, entry.scale, offset, entry.outline, count));
      offset += count;
    }
    return ProjectionFaces(null, 1.0, _ -> [], list);
  }

  static function buildBody(mesh:Mesh, scale:Float, faceOffset:Int, outline:(Int) -> Array<Array<Vector>>,
      faceCount:Int = -1):ProjectionBodyMesh {
    final data = mesh.vertices;
    final vertices = [for (i in 0...mesh.vertexCount) {
      final offset = i * 24;
      Vector(data.getDouble(offset) * scale, data.getDouble(offset + 8) * scale,
        data.getDouble(offset + 16) * scale);
    }];
    var count = faceCount;
    if (count < 0) {
      count = 0;
      for (range in mesh.faceRanges) {
        if (range.faceIndex + 1 > count) count = range.faceIndex + 1;
      }
    }
    return {mesh: mesh, vertices: vertices, faceOffset: faceOffset, faceCount: count, outline: outline};
  }

  /** Barycentric depth picks the front triangle across all upstream bodies and leaves openings empty. */
  public function pick(x:Float, y:Float, project:(Vector) -> Null<PerspectiveScreenPoint>):Int {
    var depth = Math.POSITIVE_INFINITY;
    var hit = -1;
    for (body in bodies) {
      final screen = [for (v in body.vertices) project(v)];
      final indices = body.mesh.indices;
      for (range in body.mesh.faceRanges) {
        var index = range.firstIndex;
        while (index < range.endIndex()) {
          final a = screen[indices.getInt32(index * 4)];
          final b = screen[indices.getInt32(index * 4 + 4)];
          final c = screen[indices.getInt32(index * 4 + 8)];
          index += 3;
          if (a == null || b == null || c == null) continue;
          final ux = b.x - a.x;
          final uy = b.y - a.y;
          final vx = c.x - a.x;
          final vy = c.y - a.y;
          final area = ux * vy - uy * vx;
          if (Math.abs(area) < 1e-10) continue;
          final u = ((x - a.x) * vy - (y - a.y) * vx) / area;
          final v = (ux * (y - a.y) - uy * (x - a.x)) / area;
          if (u < -1e-9 || v < -1e-9 || u + v > 1.000000001) continue;
          final z = a.depth + u * (b.depth - a.depth) + v * (c.depth - a.depth);
          if (z < depth) {
            depth = z;
            hit = body.faceOffset + range.faceIndex;
          }
        }
      }
    }
    return hit;
  }
}
