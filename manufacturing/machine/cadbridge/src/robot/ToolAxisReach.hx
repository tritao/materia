package materia.cadbridge.robot;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
/** Articulated chain and named TCP connector evaluated by `ToolAxisReach`. */
typedef ToolReachChain = {
  joints:Array<String>,
  limits:Array<{lower:Float, upper:Float}>,
  occurrence:String,
  connector:String
}

/** Position and axis target (with optional roll x-axis) for `ToolAxisReach.solve`. */
typedef ToolAxisTarget = {
  position:{x:Float, y:Float, z:Float},
  direction:{x:Float, y:Float, z:Float},
  ?xDirection:{x:Float, y:Float, z:Float}
}

private typedef ReachEvaluationContext = {
  final state:AssemblyState;
  final joints:Array<String>;
  final target:{x:Float, y:Float, z:Float};
  final direction:{x:Float, y:Float, z:Float};
  final occurrence:String;
  final connector:String;
  final xDirection:Null<{x:Float, y:Float, z:Float}>;
}

/** Design-only reach check for a named TCP and axis, with joint limits and free roll. */
class ToolAxisReach {
  /** Weight of one unit of direction error against one millimetre of position error. */
  static inline final DIRECTION_WEIGHT:Float = 200;

  /** The joint values that put the tip on `target` with the wire along `direction`, or null. */
  public static function solve(state:AssemblyState,
      chain:ToolReachChain,
      target:ToolAxisTarget,
      seed:Array<Float>,
      ?residualTolerance:Float):Null<Array<Float>> {
    if (residualTolerance != null && (!Math.isFinite(residualTolerance)
      || residualTolerance <= 0)) {
      throw "Tool reach residual tolerance must be finite and positive";
    }
    final joints = chain.joints;
    final limits = chain.limits;
    final xDirection = target.xDirection;
    final context:ReachEvaluationContext = {
      state: state,
      joints: joints,
      target: target.position,
      direction: target.direction,
      occurrence: chain.occurrence,
      connector: chain.connector,
      xDirection: xDirection
    };
    var q = [for (j in 0...joints.length) Math.min(limits[j].upper, Math.max(limits[j].lower, seed[j]))];
    var residual = evaluate(context, q);
    var damping = 1.0;
    for (_ in 0...120) {
      if (norm(residual)
        < (residualTolerance ?? (if (xDirection == null) 0.05 else 0.005))) {
        return q;
      }
      final jacobian:Array<Array<Float>> = [];
      for (j in 0...joints.length) {
        final step = q.copy();
        final h = q[j] + 1e-4 <= limits[j].upper ? 1e-4 : -1e-4;
        step[j] += h;
        final moved = evaluate(context, step);
        jacobian.push([for (k in 0...residual.length)(moved[k] - residual[k]) / h]);
      }
      // (J^T J + damping I) delta = -J^T r, with jacobian[j][k] = d residual k / d joint j.
      final normal:Array<Array<Float>> = [];
      for (a in 0...joints.length) {
        final row:Array<Float> = [];
        for (b in 0...joints.length) {
          var sum = a == b ? damping : 0.0;
          for (k in 0...residual.length) sum += jacobian[a][k] * jacobian[b][k];
          row.push(sum);
        }
        var rhs = 0.0;
        for (k in 0...residual.length) rhs -= jacobian[a][k] * residual[k];
        row.push(rhs);
        normal.push(row);
      }
      final delta = gauss(normal);
      final next = [for (j in 0...joints.length) Math.min(limits[j].upper, Math.max(limits[j].lower, q[j] + delta[j]))];
      final nextResidual = evaluate(context, next);
      if (norm(nextResidual) < norm(residual)) {
        q = next;
        residual = nextResidual;
        damping = Math.max(1e-6, damping * 0.5);
      } else {
        damping *= 4;
      }
    }
    return if (norm(residual)
      < (residualTolerance ?? (if (xDirection == null) 0.5 else 0.005))) q else null;
  }

  /** Full socket orientation, including roll; the free-axis solver's existing tolerance is unchanged. */
  public static function solveFrame(state:AssemblyState,
      chain:ToolReachChain,
      target:materia.assembly.AssemblyRecord.AssemblyFrame,
      seed:Array<Float>,
      residualTolerance:Float = 0.005):Null<Array<Float>> return solve(state,
    chain,
    {
      position: {x: target.x, y: target.y, z: target.z},
      direction: AssemblyFrames.transformVector(target, 0, 0, 1),
      xDirection: AssemblyFrames.transformVector(target, 1, 0, 0)
    },
    seed,
    residualTolerance);

  static function evaluate(context:ReachEvaluationContext, q:Array<Float>):Array<Float> {
    final state = context.state;
    final joints = context.joints;
    final target = context.target;
    final direction = context.direction;
    final xDirection = context.xDirection;
    for (i in 0...joints.length) state.setJoint(joints[i], q[i]);
    state.forwardKinematics();
    final tcp = state.worldConnector(context.occurrence, context.connector);
    final wire = AssemblyFrames.transformVector(tcp, 0, 0, 1);
    final residual = [
      tcp.x - target.x,
      tcp.y - target.y,
      tcp.z - target.z,
      DIRECTION_WEIGHT * (wire.x - direction.x),
      DIRECTION_WEIGHT * (wire.y - direction.y),
      DIRECTION_WEIGHT * (wire.z - direction.z)
    ];
    if (xDirection != null) {
      final x = AssemblyFrames.transformVector(tcp, 1, 0, 0);
      residual.push(DIRECTION_WEIGHT * (x.x - xDirection.x));
      residual.push(DIRECTION_WEIGHT * (x.y - xDirection.y));
      residual.push(DIRECTION_WEIGHT * (x.z - xDirection.z));
    }
    return residual;
  }

  static function norm(values:Array<Float>):Float {
    var sum = 0.0;
    for (value in values) sum += value * value;
    return Math.sqrt(sum);
  }

  /** Solves an augmented n x (n+1) system by elimination with partial pivoting. */
  static function gauss(matrix:Array<Array<Float>>):Array<Float> {
    final n = matrix.length;
    for (column in 0...n) {
      var pivot = column;
      for (row in column + 1...n) {
        if (Math.abs(matrix[row][column]) > Math.abs(matrix[pivot][column])) pivot = row;
      }
      final swap = matrix[column];
      matrix[column] = matrix[pivot];
      matrix[pivot] = swap;
      for (row in column + 1...n) {
        final factor = matrix[row][column] / matrix[column][column];
        for (k in column...n + 1) matrix[row][k] -= factor * matrix[column][k];
      }
    }
    final result = [for (_ in 0...n) 0.0];
    var i = n - 1;
    while (i >= 0) {
      var sum = matrix[i][n];
      for (k in i + 1...n) sum -= matrix[i][k] * result[k];
      result[i] = sum / matrix[i][i];
      i--;
    }
    return result;
  }
}
