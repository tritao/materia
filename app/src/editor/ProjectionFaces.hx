package app.editor;

import app.PerspectiveCamera.PerspectiveScreenPoint;
import cadkit.Mesh;
import cadkit.modeling.Vector;

/** Pick on the upstream solid's mesh. The final part can have different holes and face indices. */
class ProjectionFaces {
  final mesh:Mesh;
  final vertices:Array<Vector>;
  public final outline:Int->Array<Array<Vector>>;

  public function new(mesh:Mesh, scale:Float, outline:Int->Array<Array<Vector>>) {
    this.mesh = mesh;
    this.outline = outline;
    final data = mesh.vertices;
    vertices = [for (i in 0...mesh.vertexCount) {
      final offset = i * 24;
      new Vector(data.getDouble(offset) * scale, data.getDouble(offset + 8) * scale,
        data.getDouble(offset + 16) * scale);
    }];
  }

  /** Barycentric depth picks the front triangle and leaves openings empty. */
  public function pick(x:Float, y:Float, project:Vector->Null<PerspectiveScreenPoint>):Int {
    final screen = [for (v in vertices) project(v)];
    final indices = mesh.indices;
    var depth = 1e30;
    var hit = -1;
    for (range in mesh.faceRanges) {
      var index = range.firstIndex;
      while (index < range.endIndex()) {
        final a = screen[indices.getInt32(index * 4)];
        final b = screen[indices.getInt32(index * 4 + 4)];
        final c = screen[indices.getInt32(index * 4 + 8)];
        index += 3;
        if (a == null || b == null || c == null) continue;
        final ux = b.x - a.x, uy = b.y - a.y, vx = c.x - a.x, vy = c.y - a.y;
        final area = ux * vy - uy * vx;
        if (Math.abs(area) < 1e-10) continue;
        final u = ((x - a.x) * vy - (y - a.y) * vx) / area;
        final v = (ux * (y - a.y) - uy * (x - a.x)) / area;
        if (u < -1e-9 || v < -1e-9 || u + v > 1.000000001) continue;
        final z = a.depth + u * (b.depth - a.depth) + v * (c.depth - a.depth);
        if (z < depth) {
          depth = z;
          hit = range.faceIndex;
        }
      }
    }
    return hit;
  }
}
