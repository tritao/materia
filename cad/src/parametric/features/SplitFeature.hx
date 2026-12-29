package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/**
 * Splits/trims a target solid by a datum plane `(planeOrigin, planeNormal)`, keeping either the
 * positive half-space `(P - origin) · normal >= 0` (`keepNegative == false`) or the negative
 * half-space `(P - origin) · normal <= 0` (`keepNegative == true`).
 */
class SplitFeature extends Feature {
  public final planeNormal:Vector;

  public function new(public final target:Feature, public final planeOrigin:Vector, planeNormal:Vector,
      public final keepNegative:Bool = false) {
    super();
    this.planeNormal = planeNormal.normalized();
  }

  override public function serializationType():String {
    return "split";
  }

  override public function dependencies():Array<FeatureId> {
    return [target.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [target];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final targetShape = context.shape(target);
    final bounds = targetShape.bounds();
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    final minX = lo.get_x();
    final minY = lo.get_y();
    final minZ = lo.get_z();
    final maxX = hi.get_x();
    final maxY = hi.get_y();
    final maxZ = hi.get_z();

    final keepN = keepNegative ? planeNormal.scale(-1.0) : planeNormal;
    final xs = [minX, maxX];
    final ys = [minY, maxY];
    final zs = [minZ, maxZ];
    var minD = Math.POSITIVE_INFINITY;
    var maxD = Math.NEGATIVE_INFINITY;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final d = (x - planeOrigin.x) * keepN.x + (y - planeOrigin.y) * keepN.y + (z - planeOrigin.z) * keepN.z;
          if (d < minD) minD = d;
          if (d > maxD) maxD = d;
        }
      }
    }

    if (maxD <= 1e-9) {
      throw ParametricError("split plane removes the entire solid");
    }
    if (minD >= -1e-9) {
      return EvaluationResult.fromOperation(Location(Plane.XY()).applyOperation(targetShape));
    }

    final cx = 0.5 * (minX + maxX);
    final cy = 0.5 * (minY + maxY);
    final cz = 0.5 * (minZ + maxZ);
    final dxB = maxX - minX;
    final dyB = maxY - minY;
    final dzB = maxZ - minZ;
    final diag = Math.sqrt(dxB * dxB + dyB * dyB + dzB * dzB);
    final extent = Math.max(10.0, diag * 2.0 + 10.0);

    final centerD = (cx - planeOrigin.x) * keepN.x + (cy - planeOrigin.y) * keepN.y + (cz - planeOrigin.z) * keepN.z;
    final planeCenter = Vector(cx - keepN.x * centerD, cy - keepN.y * centerD, cz - keepN.z * centerD);
    final cutDir = keepN.scale(-1.0);
    final xDir = DocumentHxon.holeXDirection(cutDir);
    final yDir = cutDir.cross(xDir).normalized();
    final boxOrigin = planeCenter.subtract(xDir.scale(extent)).subtract(yDir.scale(extent));

    final rawBox = Shape.box(2.0 * extent, 2.0 * extent, extent);
    defer rawBox.close();
    final cutter = Location(Plane(boxOrigin, xDir, cutDir)).apply(rawBox);
    defer cutter.close();

    final operation = targetShape.cutOperation(cutter);
    final checkShape = operation.resultShape();
    final valid = checkShape.subshapeCount(CadKit.ShapeKind.Solid) >= 1 && checkShape.volume() > 1e-9;
    checkShape.close();
    if (!valid) {
      operation.close();
      throw ParametricError("split plane removes the entire solid");
    }
    return EvaluationResult.fromOperation(operation);
  }
}
