package bimkit.ui;

import NativeKitScene;
import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceRoutes;
import archkit.ServiceLayout.ServiceSegment;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import std.bytes.Bytes;

/** Shows the service routes of a building in the 3D view: a tube for each segment and a node at each point. */
class ServiceRouteGeometry {
  static inline final SIDES = 12;
  static inline final RINGS = 6;
  /** The edge of the cube at a device or at a point without a run, in mm. */
  static inline final DEVICE = 80.0;
  static inline final UNUSED = 0x8a9097;

  public static function segmentId(segment:ServiceSegment):String
    return "hxon:" + segment.id + ":derived:segment/" + segment.index;

  public static function pointId(point:ServicePoint):String return "hxon:" + point.id;

  /** `mesh` keeps a mesh under a key, and builds it only when no earlier one is there. */
  public static function add(routes:ServiceRoutes, records:Array<SceneObjectData>,
      mesh:(key:String, build:() -> GeometryData) -> Void):Void {
    for (s in routes.segments) {
      final dx = s.b.x - s.a.x;
      final dy = s.b.y - s.a.y;
      final dz = s.b.z - s.a.z;
      final radius = s.diameter / 2;
      final key = 'service-tube/$dx/$dy/$dz/${s.diameter}';
      mesh(key, () -> tube(dx, dy, dz, radius));
      final size = extent(dx, dy, dz, radius);
      records.push(record(segmentId(s), '${s.label} / ${s.system} ${s.diameter} mm / ${s.index}', "cad-preview", key,
        (s.a.x + s.b.x) / 2, (s.a.y + s.b.y) / 2, (s.a.z + s.b.z) / 2, size[0], size[1], size[2], s.color()));
    }
    for (p in routes.points) {
      final segment = routes.at(p);
      if (p.device != "" || segment == null) {
        final label = p.device == "" ? "service point" : p.device;
        records.push(record(pointId(p), '${p.label} / $label', "rectangle", null, p.x, p.y, p.z, DEVICE, DEVICE, DEVICE,
          segment?.color() ?? UNUSED));
        continue;
      }
      // Wide enough to fill the outside of a bend, and to be found on a thin cable.
      final widest = routes.segments.fold(0,
        (wide, s) -> s.a.id == p.id || s.b.id == p.id ? wide.max(s.diameter) : wide);
      final diameter = Math.max(widest * 1.3, 30);
      final key = 'service-node/$diameter';
      mesh(key, () -> ball(diameter / 2));
      records.push(record(pointId(p), '${p.label} / service point', "cad-preview", key, p.x, p.y, p.z, diameter,
        diameter, diameter, segment.color()));
    }
  }

  static function record(id:String, label:String, type:String, key:Null<String>, x:Float, y:Float, z:Float, width:Float,
      height:Float, depth:Float, color:Int):SceneObjectData return SceneObjectData {
        id,
        label,
        type,
        meshSnapshot = key,
        x = x / 1000,
        y = y / 1000,
        z = z / 1000,
        width = width / 1000,
        height = height / 1000,
        depth = depth / 1000,
        red = ((color >> 16) & 255) / 255,
        green = ((color >> 8) & 255) / 255,
        blue = (color & 255) / 255,
        visible = true,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      };

  /** The box around a tube with flat ends. */
  static function extent(dx:Float, dy:Float, dz:Float, radius:Float):Array<Float> {
    final length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    return [for (d in [dx, dy, dz]) {
      final along = d / length;
      Math.abs(d) + 2 * radius * Math.sqrt(Math.max(0, 1 - along * along));
    }];
  }

  /** A tube along a vector, about its middle. */
  static function tube(dx:Float, dy:Float, dz:Float, radius:Float):GeometryData {
    final length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    final w = [dx / length, dy / length, dz / length];
    // Two directions across the tube. The first starts from the axis that the tube follows least.
    final flat = Math.abs(w[2]) < 0.9;
    final cross = flat ? [-w[1], w[0], 0.0] : [0.0, -w[2], w[1]];
    final scale = Math.sqrt(cross[0] * cross[0] + cross[1] * cross[1] + cross[2] * cross[2]);
    final u = [for (c in cross) c / scale];
    final v = [w[1] * u[2] - w[2] * u[1], w[2] * u[0] - w[0] * u[2], w[0] * u[1] - w[1] * u[0]];
    final mesh = Triangles();
    function normal(side:Int):Array<Float> {
      final angle = 2 * Math.PI * side / SIDES;
      final c = Math.cos(angle);
      final s = Math.sin(angle);
      return [for (i in 0...3) u[i] * c + v[i] * s];
    }
    function point(n:Array<Float>, end:Float):Array<Float>
      return [for (i in 0...3) n[i] * radius + w[i] * length / 2 * end];
    final back = [for (c in w) -c];
    for (side in 0...SIDES) {
      final n = normal(side);
      final m = normal(side + 1);
      final a = mesh.vertex(point(n, -1), n);
      final b = mesh.vertex(point(m, -1), m);
      final c = mesh.vertex(point(m, 1), m);
      final d = mesh.vertex(point(n, 1), n);
      mesh.face(a, b, c);
      mesh.face(a, c, d);
      mesh.face(mesh.vertex(point([0.0, 0.0, 0.0], 1), w), mesh.vertex(point(n, 1), w), mesh.vertex(point(m, 1), w));
      mesh.face(mesh.vertex(point([0.0, 0.0, 0.0], -1), back), mesh.vertex(point(m, -1), back),
        mesh.vertex(point(n, -1), back));
    }
    return mesh.geometry(extent(dx, dy, dz, radius));
  }

  static function ball(radius:Float):GeometryData {
    final mesh = Triangles();
    function corner(ring:Int, side:Int):Int {
      final polar = Math.PI * ring / RINGS;
      final angle = 2 * Math.PI * side / SIDES;
      final n = [Math.sin(polar) * Math.cos(angle), Math.sin(polar) * Math.sin(angle), Math.cos(polar)];
      return mesh.vertex([for (c in n) c * radius], n);
    }
    for (ring in 0...RINGS) {
      for (side in 0...SIDES) {
        final a = corner(ring, side);
        final b = corner(ring + 1, side);
        final c = corner(ring + 1, side + 1);
        final d = corner(ring, side + 1);
        if (ring < RINGS - 1) mesh.face(a, b, c);
        if (ring > 0) mesh.face(a, c, d);
      }
    }
    return mesh.geometry([2 * radius, 2 * radius, 2 * radius]);
  }
}

/** Collects a mesh in mm and writes it in metres. */
private class Triangles {
  final positions:Array<Float> = [];
  final normals:Array<Float> = [];
  final indices:Array<Int> = [];
  var count = 0;

  public function new() {}

  public function vertex(at:Array<Float>, normal:Array<Float>):Int {
    for (c in at) positions.push(c / 1000);
    for (c in normal) normals.push(c);
    return count++;
  }

  public function face(a:Int, b:Int, c:Int):Void for (index in [a, b, c]) indices.push(index);

  /** `size` is the box around the mesh, in mm. */
  public function geometry(size:Array<Float>):GeometryData {
    function floats(values:Array<Float>):Bytes {
      final bytes = Bytes.alloc(values.length * 4);
      for (i in 0...values.length) bytes.setFloat(i * 4, values[i]);
      return bytes;
    }
    final order = Bytes.alloc(indices.length * 4);
    for (i in 0...indices.length) order.setInt32(i * 4, indices[i]);
    final half = [for (s in size) s / 2000];
    final mesh = GeometryData();
    mesh.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, floats(positions), count, 12);
    mesh.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, floats(normals), count, 12);
    mesh.setIndexBuffer(order, indices.length);
    mesh.setBounds(-half[0], -half[1], -half[2], half[0], half[1], half[2]);
    return mesh;
  }
}
