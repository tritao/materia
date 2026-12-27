package materia.project;

import std.bytes.Bytes;
struct MeshMassData {
  public final volume:Float;
  public final centerOfMass:Array<Float>;
  /** Unit-density inertia tensor about the centre, row major, in model-unit^5. */
  public final inertia:Array<Float>;
}

/** Integrates a closed, consistently wound triangle mesh as signed tetrahedra. */
class MeshMassProperties {
  public static function compute(vertices:Bytes, indices:Bytes):MeshMassData {
    if (vertices == null || indices == null
      || vertices.length % 24 != 0 || indices.length % 12 != 0) {
      throw "Invalid mesh for mass properties";
    }
    var volume = 0.0;
    final first = [0.0, 0.0, 0.0];
    final second = [for (_ in 0...9) 0.0];
    for (triangle in 0...(indices.length / 12).toInt()) {
      final points:Array<Array<Float>> = [];
      for (corner in 0...3) {
        final index = indices.getInt32(triangle * 12 + corner * 4);
        if (index < 0 || index * 24 + 24 > vertices.length) throw "Invalid mesh index for mass properties";
        points.push([for (axis in 0...3) vertices.getDouble(index * 24 + axis * 8)]);
      }
      final a = points[0];
      final b = points[1];
      final c = points[2];
      final tetra = (a[0]
        * (b[1] * c[2] - b[2] * c[1]) + a[1] * (b[2] * c[0] - b[0] * c[2]) + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6.0;
      volume += tetra;
      for (axis in 0...3) first[axis] += tetra * (a[axis] + b[axis] + c[axis]) / 4.0;
      for (row in 0...3) {
        for (column in 0...3) {
          final sumRow = a[row] + b[row] + c[row];
          final sumColumn = a[column] + b[column] + c[column];
          final paired = a[row] * a[column] + b[row] * b[column] + c[row] * c[column];
          second[row * 3 + column] += tetra * (sumRow * sumColumn + paired) / 20.0;
        }
      }
    }
    if (!Math.isFinite(volume) || Math.abs(volume) < 1e-12) throw "Mesh has no closed positive volume";
    final sign = volume < 0 ? -1.0 : 1.0;
    volume *= sign;
    final center = [for (axis in 0...3) first[axis] * sign / volume];
    final trace = sign * (second[0] + second[4] + second[8]);
    final distanceSquared = center[0] * center[0] + center[1] * center[1] + center[2] * center[2];
    final inertia:Array<Float> = [];
    for (row in 0...3) {
      for (column in 0...3) {
        final identity = row == column ? 1.0 : 0.0;
        inertia.push(identity * trace
          - sign * second[row * 3 + column] - volume * (identity * distanceSquared - center[row] * center[column]));
      }
    }
    return MeshMassData(volume:, centerOfMass: center, inertia:);
  }
}
