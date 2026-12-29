package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.collision.CollisionDistance;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPair;
import materia.collision.native.NativeCollisionWorld;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

/** Convex material queries through CollisionKit, in press-frame mm. */
class CoalPrismQuery implements SheetCollisionQuery {
  // Coal's absolute EPA tolerance is 1e-6 native units. Micrometres keep it
  // below the declared mm penetration tolerance without lowering its solver tolerance.
  static inline final NATIVE_SCALE:Float = 1000;
  public function new(public final penetrationTolerance:Float = 1e-8) {
    if (!Math.isFinite(penetrationTolerance)
      || penetrationTolerance < 0) {
      throw "Collision penetration tolerance must be finite nonnegative mm";
    }
  }

  public function overlap(a:ConvexPrism, b:ConvexPrism):Bool return separation(a, b) < -penetrationTolerance;

  /** Positive support gaps certify clearance independently of the solver's distance estimate. */
  public function separation(a:ConvexPrism, b:ConvexPrism):Float {
    // Most pairs are far apart; separated bounds already certify a positive lower bound.
    final gap = boxGap(a.vertices(), b.vertices());
    if (gap > 0) return gap;
    final sampled = query(a, b);
    final distance = sampled.distance / NATIVE_SCALE;
    if (distance <= 0) return distance;
    final direction = Vector(sampled.normal[0], sampled.normal[1], sampled.normal[2]);
    final length = direction.length();
    if (!Math.isFinite(length) || length <= 0) {
      throw SheetDiagnosis("press.collision-query",
        "CollisionKit returned no separating direction",
        [a.id, b.id]);
    }
    final normal = direction.scale(1 / length);
    final pointsA = a.vertices();
    final pointsB = b.vertices();
    final origin = pointsA[0];
    var lowA = Math.POSITIVE_INFINITY;
    var highA = Math.NEGATIVE_INFINITY;
    var lowB = Math.POSITIVE_INFINITY;
    var highB = Math.NEGATIVE_INFINITY;
    for (point in pointsA) {
      final projection = point.subtract(origin).dot(normal);
      lowA = Math.min(lowA, projection);
      highA = Math.max(highA, projection);
    }
    for (point in pointsB) {
      final projection = point.subtract(origin).dot(normal);
      lowB = Math.min(lowB, projection);
      highB = Math.max(highB, projection);
    }
    // An unconverged direction can fail to prove clearance. Request refinement
    // rather than using the estimated witness-point distance as a lower bound.
    return Math.max(0, Math.max(lowB - highA, lowA - highB));
  }

  function query(a:ConvexPrism, b:ConvexPrism):CollisionDistance {
    final pointsA = a.vertices();
    final pointsB = b.vertices();
    final origin = pointsA[0];
    // Cancel a common translation before the native query, retaining small physical gaps.
    final world = NativeCollisionWorld();
    var sampled:CollisionDistance;
    try {
      final bodyA = world.addBody(0);
      final bodyB = world.addBody(0);
      final objectA = world.add(bodyA, Transform3.identity(), CollisionGeometry.Convex(points(pointsA, origin)));
      final objectB = world.add(bodyB, Transform3.identity(), CollisionGeometry.Convex(points(pointsB, origin)));
      final measured = world.pairDistances([CollisionPair(objectA, objectB, bodyA, bodyB)]);
      if (measured.length != 1
        || !Math.isFinite(measured[0].distance)) {
        throw "CollisionKit did not return one finite convex distance";
      }
      sampled = measured[0];
      // Coal's hard solver fallback has a finite negative scalar but NaN witnesses.
      for (values in [sampled.pointA, sampled.pointB, sampled.normal]) {
        if (values.length != 3) throw "CollisionKit returned an incomplete convex witness";
        for (value in values) {
          if (!Math.isFinite(value)) throw "CollisionKit returned a nonfinite convex witness";
        }
      }
    } catch (failure:Exception) {
      world.dispose();
      throw SheetDiagnosis("press.collision-query",
        "CollisionKit convex query failed: " + '$failure',
        [a.id, b.id]);
    }
    world.dispose();
    return sampled;
  }

  /** Distance between axis-aligned bounds: a lower bound on prism distance, exact for aligned boxes. */
  static function boxGap(pointsA:ReadonlyArray<Vector>, pointsB:ReadonlyArray<Vector>):Float {
    var squared = 0.0;
    for (axis in 0...3) {
      var lowA = Math.POSITIVE_INFINITY;
      var highA = Math.NEGATIVE_INFINITY;
      var lowB = Math.POSITIVE_INFINITY;
      var highB = Math.NEGATIVE_INFINITY;
      for (point in pointsA) {
        final value = if (axis == 0) point.x else if (axis == 1) point.y else point.z;
        lowA = Math.min(lowA, value);
        highA = Math.max(highA, value);
      }
      for (point in pointsB) {
        final value = if (axis == 0) point.x else if (axis == 1) point.y else point.z;
        lowB = Math.min(lowB, value);
        highB = Math.max(highB, value);
      }
      final gap = Math.max(lowB - highA, lowA - highB);
      if (gap > 0) squared += gap * gap;
    }
    return Math.sqrt(squared);
  }

  static function points(vertices:ReadonlyArray<Vector>, origin:Vector):Array<Float> {
    final result:Array<Float> = [];
    for (vertex in vertices) {
      final point = vertex.subtract(origin);
      result.push(point.x * NATIVE_SCALE);
      result.push(point.y * NATIVE_SCALE);
      result.push(point.z * NATIVE_SCALE);
    }
    return result;
  }
}
