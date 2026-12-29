package materia.robot.kinematics;

import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeIdentity;
import materia.spatial.Transform3;

/**
 * The effort each joint must exert to hold a robot still against gravity, from its own links' masses and centres of mass:
 * the derivative of potential energy, per runtime joint, with gravity along -Z of the robot's root frame. `actuated`
 * carries coupled joints' loads to the drives that move them by virtual work (a lead screw's carriage weight becomes
 * torque on its motor). This is a drive's model-based torque feedforward
 * (gravity compensation); it has no gains or tolerances of its own.
 */
class GravityTorques {
  public static inline final G = 9.81;

  final model:KinematicModel;
  final state:KinematicState;
  final snapshot:KinematicSnapshot;
  final runtimeDofs:Array<Int>;
  final linkBodies:Array<Int>;
  final jacBuffer:Array<Float> = [];
  final poseBuffer:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0];
  final tauBuffer:Array<Float> = [];
  var cachedDriven:Null<Array<Int>> = null;
  var cachedRoots:Array<Int> = [];
  var cachedLoad:Array<Float> = [];
  var cachedA:Array<Array<Float>> = [];
  var cachedM:Array<Array<Float>> = [];
  /** Each joint as a combination of root (uncoupled) joints: `coefficients[j]` maps root -> d q_j / d q_root. */
  final coefficients:Array<Map<Int, Float>>;

  public function new(final robot:RobotModel, identity:RobotRuntimeIdentity) {
    model = RobotKinematics.compile(robot);
    state = KinematicState(model);
    snapshot = KinematicSnapshot(model);
    runtimeDofs = [for (i in 0...model.dofCount()) identity.jointIndex(robot.joints[model.dofJoint[i]].id)];
    linkBodies = [for (link in robot.links) model.bodyIndex(link.id)];
    final terms = [for (c in robot.couplings) {
      leader: identity.jointIndex(c.leader),
      follower: identity.jointIndex(c.follower),
      ratio: c.ratio
    }];
    final count = robot.joints.length;
    final coupled = [for (_ in 0...count) false];
    for (t in terms) coupled[t.follower] = true;
    final maps:Array<Null<Map<Int, Float>>> = [for (j in 0...count) coupled[j] ? null : [j => 1.0]];
    // A follower is the sum of its terms: compose once every one of its leaders is known.
    final pending = [for (j in 0...count) if (coupled[j]) j];
    while (pending.length > 0) {
      var progressed = false;
      for (f in pending.copy()) {
        final own = terms.filter(t -> t.follower == f);
        if (own.any(t -> maps[t.leader] == null)) continue;
        final map = Map<Int, Float>();
        for (t in own) {
          final leader = maps[t.leader];
          if (leader != null) {
            for (root => value in leader) {
              final before:Null<Float> = map.get(root);
              final c:Null<Float> = value;
              map.set(root, (before ?? 0.0) + t.ratio * (c ?? 0.0));
            }
          }
        }
        maps[f] = map;
        pending.remove(f);
        progressed = true;
      }
      if (!progressed) throw "Joint couplings form a cycle";
    }
    coefficients = [for (m in maps) m ?? Map<Int, Float>()];
  }

  /** Places the robot's root (metres) when it is not at the world origin, so gravity is measured in the right frame. */
  public function mount(root:Transform3):Void state.setRootPose(model.bodyIndex(robot.links[0].id), root);

  /**
   * The holding effort of every joint on its own (runtime joint order; N m or N), for joint positions `q` in runtime order.
   * `payloads` add point masses carried by links (runtime link index, world point in metres, kg).
   */
  public function torques(q:Array<Float>, ?payloads:Array<{link:Int, point:Array<Float>, mass:Float}>):Array<Float> {
    final result:Array<Float> = [];
    result.resize(q.length);
    torquesInto(q, result, payloads);
    return result;
  }

  function torquesInto(q:Array<Float>, result:Array<Float>,
      ?payloads:Array<{link:Int, point:Array<Float>, mass:Float}>):Void {
    for (i in 0...runtimeDofs.length) state.q[i] = q[runtimeDofs[i]];
    snapshot.evaluate(state);
    if (result.length != q.length) result.resize(q.length);
    for (i in 0...q.length) result[i] = 0.0;
    final n = model.dofCount();
    function add(body:Int, x:Float, y:Float, z:Float, mass:Float):Void {
      final jac = snapshot.pointJacobian(body, x, y, z, jacBuffer);
      for (i in 0...n) result[runtimeDofs[i]] += mass * G * jac[2 * n + i];
    }
    for (index in 0...robot.links.length) {
      final link = robot.links[index];
      if (link.mass > 0) {
        final body = linkBodies[index], c = link.centerOfMass;
        snapshot.bodyPoseInto(body, poseBuffer, 0);
        final qx = poseBuffer[3], qy = poseBuffer[4], qz = poseBuffer[5], qw = poseBuffer[6];
        final cx = c[0], cy = c[1], cz = c[2];
        final tx = 2.0 * (qy * cz - qz * cy);
        final ty = 2.0 * (qz * cx - qx * cz);
        final tz = 2.0 * (qx * cy - qy * cx);
        final px = poseBuffer[0] + cx + qw * tx + (qy * tz - qz * ty);
        final py = poseBuffer[1] + cy + qw * ty + (qz * tx - qx * tz);
        final pz = poseBuffer[2] + cz + qw * tz + (qx * ty - qy * tx);
        add(body, px, py, pz, link.mass);
      }
    }
    if (payloads != null) {
      for (payload in payloads) {
        add(linkBodies[payload.link], payload.point[0], payload.point[1], payload.point[2],
          payload.mass);
      }
    }
  }

  /**
   * The efforts the drives on `driven` joints must supply to hold the robot at `q` (runtime order; zero elsewhere). Each
   * joint's load is summed onto the root joints it moves with (by virtual work through the couplings); the drives' efforts
   * are the least-norm efforts that produce those root loads, so a lead screw's motor carries its carriage's weight and two
   * motors on one axis share it. Root joints no drive moves are left to whatever holds them.
   */
  public function actuated(q:Array<Float>, driven:Array<Int>,
      ?payloads:Array<{link:Int, point:Array<Float>, mass:Float}>):Array<Float> {
    final result:Array<Float> = [];
    result.resize(q.length);
    actuatedInto(q, driven, result, payloads);
    return result;
  }

  /** Like `actuated`, writing into caller-owned `result` without per-tick workspace allocations. */
  public function actuatedInto(q:Array<Float>, driven:Array<Int>, result:Array<Float>,
      ?payloads:Array<{link:Int, point:Array<Float>, mass:Float}>):Void {
    torquesInto(q, tauBuffer, payloads);
    if (result.length != q.length) result.resize(q.length);
    for (i in 0...q.length) result[i] = 0.0;
    final prev = cachedDriven;
    var sameDriven = prev != null && prev.length == driven.length;
    if (sameDriven && prev != null) {
      for (i in 0...driven.length) {
        if (prev[i] != driven[i]) {
          sameDriven = false;
          break;
        }
      }
    }
    if (!sameDriven) {
      cachedDriven = driven.copy();
      final roots:Array<Int> = [];
      for (d in driven) {
        for (root in coefficients[d].keys()) {
          if (!roots.contains(root)) roots.push(root);
        }
      }
      cachedRoots = roots;
      cachedLoad = [for (_ in 0...roots.length) 0.0];
      cachedA = [for (r in roots) [for (d in driven) coefficient(d, r)]];
      final n = roots.length;
      cachedM = [for (i in 0...n) [for (k in 0...n) {
        var sum = 0.0;
        for (c in 0...driven.length) sum += cachedA[i][c] * cachedA[k][c];
        sum;
      }]];
    }
    final roots = cachedRoots;
    final n = roots.length;
    if (n == 0) return;
    for (i in 0...n) {
      var r = roots[i], sum = 0.0;
      for (j in 0...tauBuffer.length) {
        if (tauBuffer[j] != 0) sum += coefficient(j, r) * tauBuffer[j];
      }
      cachedLoad[i] = sum;
    }
    final y = solve(cachedM, cachedLoad);
    for (c in 0...driven.length) {
      var effort = 0.0;
      for (i in 0...n) effort += cachedA[i][c] * y[i];
      result[driven[c]] = effort;
    }
  }

  /** d q_joint / d q_root: how far `joint` moves per unit of `root` (zero when they are not coupled). */
  function coefficient(joint:Int, root:Int):Float {
    final c:Null<Float> = coefficients[joint].get(root);
    return c ?? 0.0;
  }

  /** Gaussian elimination with partial pivoting; a root no drive can move gets no effort. */
  static function solve(matrix:Array<Array<Float>>, rhs:Array<Float>):Array<Float> {
    final n = rhs.length;
    final m = [for (row in matrix) row.copy()];
    final b = rhs.copy();
    for (col in 0...n) {
      var best = col;
      for (row in col + 1...n) {
        if (Math.abs(m[row][col]) > Math.abs(m[best][col])) best = row;
      }
      final swap = m[col];
      m[col] = m[best];
      m[best] = swap;
      final t = b[col];
      b[col] = b[best];
      b[best] = t;
      if (Math.abs(m[col][col]) < 1e-15) continue;
      for (row in 0...n) {
        if (row != col) {
          final f = m[row][col] / m[col][col];
          if (f == 0) continue;
          for (k in col...n) m[row][k] -= f * m[col][k];
          b[row] -= f * b[col];
        }
      }
    }
    return [for (i in 0...n) Math.abs(m[i][i]) < 1e-15 ? 0.0 : b[i] / m[i][i]];
  }

  /** Potential energy (J) at `q`: its derivative is `torques`, which `check` compares. */
  function potential(q:Array<Float>):Float {
    for (i in 0...runtimeDofs.length) state.q[i] = q[runtimeDofs[i]];
    snapshot.evaluate(state);
    var result = 0.0;
    for (link in robot.links) {
      final c = link.centerOfMass;
      final point = snapshot.bodyPose(model.bodyIndex(link.id)).transformPoint(c[0], c[1], c[2]);
      result += link.mass * G * point.z;
    }
    return result;
  }

  /** Compares `torques` at `q` with a central difference of the potential for `joints`; the count checked. */
  public function check(q:Array<Float>, joints:Array<Int>):Int {
    final analytic = torques(q);
    final epsilon = 0.00001;
    for (j in joints) {
      final plus = q.copy();
      final minus = q.copy();
      plus[j] += epsilon;
      minus[j] -= epsilon;
      final derivative = (potential(plus) - potential(minus)) / (2 * epsilon);
      if (!Math.isFinite(derivative)
        || Math.abs(derivative - analytic[j]) > Math.max(0.00001, Math.abs(derivative) * 0.000001)) {
        throw "Gravity torque differs from the potential-energy derivative";
      }
    }
    return joints.length;
  }
}
