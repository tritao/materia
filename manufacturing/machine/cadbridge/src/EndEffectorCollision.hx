package materia.cadbridge;

import materia.cad.modeling.AssemblyState;
import materia.machine.component.ComponentDetail;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffector.EndEffectorSolvedContext;
import materia.machine.robotics.EndEffectorFrames;
import materia.assembly.AssemblyFrames;
import materia.spatial.ConvexHullVertices;
import materia.spatial.LengthUnit;
import std.bytes.Bytes;

struct CollisionPiece {
  public final memberIds:Array<String>;
  public final vertices:Array<Float>;
}
struct CollisionDiagnostic {
  public final instanceId:String;
  public final warning:Null<String>;
  public final errorRatio:Float;
}
typedef EndEffectorCollisionResult = {
  pieces:Array<CollisionPiece>,
  merged:Array<String>,
  excluded:Array<String>,
  diagnostics:Array<CollisionDiagnostic>,
  padding:Float
};

/** Geometry policy, in millimetres except for the piece limit. Small members
 * merge only when within minFeature of another piece; maxPieces forces merges.
 */
class EndEffectorCollisionOptions {

  public function new(public final minFeature:Float = 10, public final maxPieces:Int = 16,
      public final padding:Float = 0) {
    if (!Math.isFinite(minFeature) || minFeature < 0
      || maxPieces < 1 || !Math.isFinite(padding) || padding < 0) {
      throw "Invalid end effector collision options";
    }
  }
}

/** Conservative per-member convex pieces in the robot flange frame. */
class EndEffectorCollision {
  public static function pieces(effector:EndEffector,
      ?state:AssemblyState,
      ?options:EndEffectorCollisionOptions,
      ?solved:EndEffectorSolvedContext):EndEffectorCollisionResult {
    if (effector == null) throw "End effector is required";
    final settings = options ?? EndEffectorCollisionOptions();
    final context = solved ?? effector.solve(state);
    final inverse = AssemblyFrames.inverse(context.mountWorld);
    final result:Array<CollisionPiece> = [];
    final excluded:Array<String> = [];
    final diagnostics:Array<CollisionDiagnostic> = [];
    for (member in effector.components()) {
      if (effector.collisionExcluded(member.id)) {
        excluded.push(member.id);
        continue;
      }
      final pose = context.poses.get(member.id);
      if (pose == null) throw 'Missing solved pose for "${member.id}"';
      final relative = AssemblyFrames.compose(inverse, pose);
      final part = member.component.geometry(Envelope);
      var mesh:materia.cad.Mesh;
      {
        defer part.close();
        mesh = part.shape.tessellateRelative();
      }
      final hull = ConvexHullVertices.enclosingFromMesh(mesh.vertices,
        mesh.vertexCount,
        0.1,
        mesh.linearDeflection + 0.05);
      final vertices:Array<Float> = [];
      for (index in 0...(hull.vertices.length / 3).toInt()) {
        final at = index * 3;
        final point = AssemblyFrames.transformPoint(relative,
          hull.vertices[at],
          hull.vertices[at + 1],
          hull.vertices[at + 2]);
        final robot = EndEffectorFrames.pointYToZ(point.x, point.y, point.z);
        vertices.push(robot.x);
        vertices.push(robot.y);
        vertices.push(robot.z);
      }
      diagnostics.push(CollisionDiagnostic(instanceId: member.id, warning: hull.warning,
        errorRatio: hull.errorRatio));
      result.push(CollisionPiece(memberIds: [member.id], vertices:));
    }
    if (result.length == 0) throw "End effector has no collision members";
    final merged:Array<String> = [];
    while (result.length > 1) {
      var smallest = -1;
      var size = Math.POSITIVE_INFINITY;
      for (index in 0...result.length) {
        final diameter = diagonal(result[index].vertices);
        var shouldMerge = result.length > settings.maxPieces;
        if (!shouldMerge
          && diameter < settings.minFeature) {
          for (other in 0...result.length) {
            if (other != index
              && boxDistance(result[index].vertices,
              result[other].vertices) <= settings.minFeature) {
              shouldMerge = true;
            }
          }
        }
        if (shouldMerge && diameter < size) {
          smallest = index;
          size = diameter;
        }
      }
      if (smallest < 0) break;
      var neighbour = -1;
      var distance = Math.POSITIVE_INFINITY;
      for (index in 0...result.length) {
        if (index != smallest) {
          final squared = boxDistance(result[smallest].vertices, result[index].vertices);
          if (squared < distance) {
            distance = squared;
            neighbour = index;
          }
        }
      }
      final absorbed = result[smallest];
      final retained = result[neighbour];
      final combined = retained.vertices.concat(absorbed.vertices);
      final mesh = Bytes.alloc((combined.length / 3).toInt() * 24);
      for (index in 0...combined.length) mesh.setDouble((index / 3).toInt() * 24 + (index % 3) * 8, combined[index]);
      final memberIds = retained.memberIds.copy();
      for (id in absorbed.memberIds) {
        memberIds.push(id);
        merged.push(id);
      }
      result[neighbour] = CollisionPiece(memberIds:,
        vertices: ConvexHullVertices.enclosingFromMesh(mesh, (combined.length / 3).toInt(), 0.1).vertices);
      result.splice(smallest, 1);
    }
    for (piece in result) {
      for (index in 0...piece.vertices.length) {
        piece.vertices[index] =
          LengthUnit.mmToMetres(piece.vertices[index]);
      }
    }
    return {
      pieces: result,
      merged: merged,
      excluded: excluded,
      diagnostics: diagnostics,
      padding: LengthUnit.mmToMetres(settings.padding)
    };
  }

  static function boxDistance(a:Array<Float>, b:Array<Float>):Float {
    final alo = bounds(a);
    final blo = bounds(b);
    var squared = 0.0;
    for (axis in 0...3) {
      final separation = Math.max(0, Math.max(alo.lo[axis] - blo.hi[axis], blo.lo[axis] - alo.hi[axis]));
      squared += separation * separation;
    }
    return Math.sqrt(squared);
  }

  static function bounds(points:Array<Float>):{lo:Array<Float>, hi:Array<Float>} {
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (index in 0...points.length) {
      final axis = index % 3;
      lo[axis] = Math.min(lo[axis], points[index]);
      hi[axis] = Math.max(hi[axis], points[index]);
    }
    return {lo: lo, hi: hi};
  }

  static function diagonal(points:Array<Float>):Float {
    final box = bounds(points);
    return Math.sqrt(Math.pow(box.hi[0] - box.lo[0], 2) + Math.pow(box.hi[1] - box.lo[1],
      2) + Math.pow(box.hi[2] - box.lo[2],
      2));
  }
}
