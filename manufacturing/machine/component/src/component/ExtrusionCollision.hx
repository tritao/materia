package materia.machine.component;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
/** Convex pieces for a union of constant-section machined plates. Round edges use 0.05 mm / 0.5 rad collision tessellation. Every hole
    is taken from the actual cap mesh, not replaced by the union's convex hull. */
class ExtrusionCollision {
  public static function pieces(parts:Array<Part>):CollisionHullFacet {
    final hulls:Array<Array<Float>> = [];
    for (part in parts) {
      final box = part.shape.bounds();
      final lo = box.get_min();
      final hi = box.get_max();
      final spans = [
        hi.get_x() - lo.get_x(),
        hi.get_y() - lo.get_y(),
        hi.get_z() - lo.get_z()
      ];
      var axis = 0;
      for (i in 1...3) {
        if (spans[i] < spans[axis]) axis = i;
      }
      final frame = if (axis == 0) F.fromRotationMatrix(0,
        0, 0, [0.0, 0, 1, 0, 1, 0, -1, 0, 0]) else if (axis == 1) F.fromRotationMatrix(0,
        0,
        0,
        [1.0, 0, 0, 0, 0, 1, 0, -1, 0]) else F.identity();
      final pose = F.inverse(frame);
      final x = F.transformVector(pose, 1, 0, 0);
      final z = F.transformVector(pose, 0, 0, 1);
      final local = Part(Location(Plane(Vector(pose.x, pose.y, pose.z),
        Vector(x.x, x.y, x.z),
        Vector(z.x, z.y, z.z))).apply(part.shape));
      defer local.close();
      final b = local.shape.bounds();
      final facet = CollisionHullFacet.fromExtrusion(local, b.get_min().get_z(), b.get_max().get_z(), 0.05, 0.5);
      for (h in facet.hulls) {
        final points:Array<Float> = [];
        for (i in 0...(h.length / 3).toInt()) {
          final p = F.transformPoint(frame, h[i * 3], h[i * 3 + 1], h[i * 3 + 2]);
          points.push(p.x);
          points.push(p.y);
          points.push(p.z);
        }
        hulls.push(points);
      }
    }
    return CollisionHullFacet(hulls);
  }
}
