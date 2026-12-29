package materia.cad.parametric;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;

/** Conversions between CadKit placements and portable assembly frames. */
class PlacementFrames {
  public static function toAssemblyFrame(placement:Placement):AssemblyFrame {
    if (placement == null) throw "CadKit placement is null";
    final plane = placement.location.plane;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return AssemblyFrames.fromRotationMatrix(plane.origin.x,
      plane.origin.y,
      plane.origin.z,
      [x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z]);
  }

  public static function fromAssemblyFrame(frame:AssemblyFrame):Placement {
    final matrix = AssemblyFrames.toRotationMatrix(frame);
    return Placement(Plane(Vector(frame.x, frame.y, frame.z),
      Vector(matrix[0], matrix[3], matrix[6]),
      Vector(matrix[2], matrix[5], matrix[8])));
  }
}
