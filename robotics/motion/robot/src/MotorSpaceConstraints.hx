package materia.motion.robot;

import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.PathTimingStream;
import materia.motion.planner.StreamingPathTimingBackend;
import materia.motion.planner.TimedPath;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.model.RobotModel;
import std.Int64;

/** Physical derivative limits in motor coordinates, including shared CoreXY drives. */
class MotorSpaceConstraints {
  public final rows:Array<Array<Float>>;
  public final rates:Array<Float>;
  public final accelerations:Array<Null<Float>>;
  public final jerks:Array<Null<Float>>;
  public final jerkProvenance:Array<String>;
  /** Each row's effort limit (N m at its motor), or null where the row is not a motor's. */
  public final efforts:Array<Null<Float>>;

  public function new(rows:Array<Array<Float>>,
      rates:Array<Float>,
      ?efforts:Array<Null<Float>>,
      ?accelerations:Array<Null<Float>>,
      ?jerks:Array<Null<Float>>,
      ?jerkProvenance:Array<String>) {
    if (rows == null
      || rates == null || rows.length != rates.length) {
      throw "Motor constraints need matching rows and rates";
    }
    if (efforts != null
      && efforts.length != rows.length) {
      throw "Motor constraints need an effort limit (or null) for each row";
    }
    for (values in [accelerations, jerks]) {
      if (values != null
        && values.length != rows.length) {
        throw "Motor derivative limits need one value per row";
      }
    }
    if (jerkProvenance != null
      && jerkProvenance.length != rows.length) {
      throw "Motor jerk provenance needs one source per row";
    }
    this.accelerations = [for (i in 0...rows.length) accelerations == null ? null : accelerations[i]];
    this.jerks = [for (i in 0...rows.length) jerks == null ? null : jerks[i]];
    this.jerkProvenance = [for (i in 0...rows.length) jerkProvenance == null ? "" : jerkProvenance[i]];
    this.rows = [for (row in rows) row.copy()];
    this.rates = rates.copy();
    this.efforts = [for (i in 0...rows.length) efforts == null ? null : efforts[i]];
    for (i in 0...rows.length) {
      if (rows[i].length == 0
        || rows[i].length != rows[0].length) {
        throw "Motor constraint rows must have matching joint counts";
      }
      for (value in rows[i]) {
        if (!Math.isFinite(value)) throw "Motor constraint coefficients must be finite";
      }
      if (!Math.isFinite(rates[i]) || rates[i] <= 0.0) throw "Motor constraint rates must be finite and positive";
      for (value in [this.accelerations[i], this.jerks[i]]) {
        if (value != null
          && (!Math.isFinite(value) || value <= 0.0)) {
          throw "Motor derivative limits must be finite and positive";
        }
      }
      if (this.jerks[i] != null && (this.jerkProvenance[i] == null
        || this.jerkProvenance[i].trim() == "")) {
        throw "Motor jerk limits need provenance";
      }
    }
  }

  /** A planned subset of independent axes; shared followers are derived from their coupling terms. */
  public static function of(model:RobotModel, jointIds:Array<String>, rateScale:Float = 1.0):MotorSpaceConstraints {
    if (!Math.isFinite(rateScale) || rateScale <= 0.0 || rateScale > 1.0) throw "Motor rate scale must be in (0, 1]";
    function weights(id:String, depth:Int):Array<Float> {
      if (depth > model.joints.length) throw "Cyclic motor coupling";
      final result = [for (_ in jointIds) 0.0];
      var coupled = false;
      for (term in model.couplings) {
        if (term.follower == id) coupled = true;
      }
      final index = jointIds.indexOf(id);
      if (!coupled && index >= 0) {
        result[index] = 1.0;
        return result;
      }
      for (term in model.couplings) {
        if (term.follower == id) {
          final source = weights(term.leader, depth + 1);
          for (i in 0...result.length) result[i] += term.ratio * source[i];
        }
      }
      return result;
    }
    final rows:Array<Array<Float>> = [];
    final rates:Array<Float> = [];
    final efforts:Array<Null<Float>> = [];
    final accelerations:Array<Null<Float>> = [];
    final jerks:Array<Null<Float>> = [];
    final sources:Array<String> = [];
    function add(row:Array<Float>,
        rate:Null<Float>,
        effort:Null<Float>,
        acceleration:Null<Float>,
        jerk:Null<Float>,
        source:String):Void {
      if (rate == null || rate <= 0.0) return;
      var nonzero = 0;
      for (value in row) {
        if (Math.abs(value) > 1e-12) nonzero++;
      }
      if (nonzero < 2) return;
      rows.push(row);
      rates.push(rate * rateScale);
      efforts.push(effort);
      accelerations.push(acceleration);
      jerks.push(jerk);
      sources.push(source);
    }
    for (joint in model.joints) {
      final mechanical = joint.mechanicalLimits ?? joint.limits;
      final effective = model.coupledLimits(joint.id, null, true);
      add(weights(joint.id, 0),
        mechanical.velocity,
        null,
        effective.maxAcceleration,
        mechanical.maxJerk,
        mechanical.jerkSource);
    }
    for (actuator in model.actuators) {
      switch actuator.transmission {
        case SimpleTransmission(joint, ratio, _):
          final candidates = [for (candidate in model.joints) if (candidate.id == joint) candidate];
          if (candidates.length != 1) throw "Motor transmission has no unique joint";
          final target = candidates[0];
          final mechanical = target.mechanicalLimits ?? target.limits;
          final acceleration = model.coupledLimits(joint, null, true).maxAcceleration;
          add([for (value in weights(joint, 0)) value * ratio],
            actuator.planningRate(),
            actuator.planningEffort(),
            acceleration == null ? null : Math.abs(ratio) * acceleration,
            mechanical.maxJerk == null ? null : Math.abs(ratio) * mechanical.requireJerk(),
            mechanical.maxJerk
            == null ? "" : '${mechanical.jerkSource}; actuator ${actuator.id}, transmission ratio $ratio');
      }
    }
    return MotorSpaceConstraints(rows, rates, efforts, accelerations, jerks, sources);
  }

  /**
   * The speed the planned joints can move at in every direction at once: the radius of the largest ball inside the rows'
   * bounds, `min(rate / |row|)`. On a CoreXY that is the 45 degree move that turns one motor at its full rate; a firmware
   * that has one speed for all directions (Klipper's `max_velocity`) can promise no more. `infinity` when no row binds.
   */
  public function inscribedSpeed():Float {
    var speed = Math.POSITIVE_INFINITY;
    for (i in 0...rows.length) {
      final norm = Math.sqrt(dot(rows[i], rows[i]));
      if (norm > 1e-12) speed = Math.min(speed, rates[i] / norm);
    }
    return speed;
  }

  /**
   * The acceleration the planned axes (`masses`, kg each) can have in every direction at once, the worst direction: a
   * firmware with one acceleration for all directions (Klipper's `max_accel`) can promise no more. An axis force F
   * reaches the motors as the torques that do the same work, `tau = (R R^T)^-1 R F` for the rows `R` that have an effort
   * limit (the least-torque solution; the motors' own `tau = R^-T F` on a CoreXY), so along the unit direction `d` motor
   * `m` carries `a * |sum_a W[m][a] mass[a] d[a]|` and the direction that loads it most is along `W[m] * mass`:
   * `min over motors of effort / |W[m] * mass|`. Drag and steady loads are not counted (the axes' own limits are the ones
   * that carry them). `infinity` when no row has an effort limit.
   */
  public function inscribedAcceleration(masses:Array<Float>):Float {
    final motors = [for (i in 0...rows.length) if (efforts[i] != null) i];
    final m = motors.length;
    if (m == 0) return Math.POSITIVE_INFINITY;
    final n = masses.length;
    final r = [for (i in motors) rows[i]];
    // A = R R^T (m x m), solved against R (m x n) for W = A^-1 R by Gauss-Jordan.
    final a = [for (i in 0...m) [for (j in 0...m) dot(r[i], r[j])]];
    final w = [for (i in 0...m) r[i].copy()];
    for (pivot in 0...m) {
      var best = pivot;
      for (row in pivot + 1...m) {
        if (Math.abs(a[row][pivot]) > Math.abs(a[best][pivot])) best = row;
      }
      if (Math.abs(a[best][pivot]) < 1e-18) throw "The motor rows do not determine the axes' forces";
      final swapA = a[pivot];
      a[pivot] = a[best];
      a[best] = swapA;
      final swapW = w[pivot];
      w[pivot] = w[best];
      w[best] = swapW;
      final scale = a[pivot][pivot];
      for (c in 0...m) a[pivot][c] /= scale;
      for (c in 0...n) w[pivot][c] /= scale;
      for (row in 0...m) {
        if (row != pivot) {
          final factor = a[row][pivot];
          if (factor == 0.0) continue;
          for (c in 0...m) a[row][c] -= factor * a[pivot][c];
          for (c in 0...n) w[row][c] -= factor * w[pivot][c];
        }
      }
    }
    var best = Math.POSITIVE_INFINITY;
    for (k in 0...m) {
      var norm = 0.0;
      for (axis in 0...n) norm += w[k][axis] * masses[axis] * w[k][axis] * masses[axis];
      norm = Math.sqrt(norm);
      final effort = efforts[motors[k]];
      if (effort != null && norm > 1e-18) best = Math.min(best, effort / norm);
    }
    return best;
  }

  function dot(row:Array<Float>, values:Array<Float>):Float {
    if (row.length != values.length) throw "Motor constraints and planned joint counts differ";
    var value = 0.0;
    for (i in 0...row.length) value += row[i] * values[i];
    return value;
  }

  function progressBounds(start:Array<Float>,
      goal:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>):{
        delta:Array<Float>,
        moving:Bool,
        velocity:Float,
        acceleration:Float,
        jerk:Float
      } {
    final delta = [for (i in 0...start.length) goal[i] - start[i]];
    var moving = false;
    for (value in delta) {
      if (Math.abs(value) > 1e-12) moving = true;
    }
    var speed = Math.POSITIVE_INFINITY, accel = Math.POSITIVE_INFINITY, jolt = Math.POSITIVE_INFINITY;
    for (i in 0...delta.length) {
      if (Math.abs(delta[i]) > 1e-12) {
        speed = Math.min(speed, velocity[i] / Math.abs(delta[i]));
        accel = Math.min(accel, acceleration[i] / Math.abs(delta[i]));
        jolt = Math.min(jolt, jerk[i] / Math.abs(delta[i]));
      }
    }
    for (i in 0...rows.length) {
      final scale = Math.abs(dot(rows[i], delta));
      if (scale > 0.0) {
        speed = Math.min(speed, rates[i] / scale);
        final a = accelerations[i], j = jerks[i];
        if (a != null) accel = Math.min(accel, a / scale);
        if (j != null) jolt = Math.min(jolt, j / scale);
      }
    }
    return {delta: delta, moving: moving, velocity: speed, acceleration: accel, jerk: jolt};
  }

  /** Include every real motor row in the same publication/rest-start envelope. */
  public function publicationScale(start:Array<Float>,
      goal:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>,
      physical:ValidationLimits,
      settings:PublishedPathClockSettings):Float {
    if (physical == null || settings == null || start.length
      != physical.jointCount) {
      throw "Published motor-space rapid needs aligned physical joints and clock settings";
    }
    final bounds = progressBounds(start, goal, velocity, acceleration, jerk);
    if (!bounds.moving) return 1;
    final claims = physical.nativeValue();
    var scale = 1.0;
    for (joint in 0...bounds.delta.length) {
      final rate = Math.abs(bounds.delta[joint]);
      if (rate == 0) continue;
      if ((claims.get_derivative_claimed(joint) & 7)
        != 7) {
        throw 'Published rapid joint $joint needs physical V/A/J claims';
      }
      scale = Math.min(scale,
        settings.sourceDerivativeScale(rate * bounds.velocity,
        rate * bounds.acceleration,
        rate * bounds.jerk,
        claims.get_max_velocity(joint),
        claims.get_max_acceleration(joint),
        claims.get_max_jerk(joint)));
    }
    for (row in 0...rows.length) {
      final rate = Math.abs(dot(rows[row], bounds.delta));
      if (rate == 0) continue;
      final a = accelerations[row];
      final j = jerks[row];
      if (a == null || j == null) throw 'Published rapid motor row $row needs stated physical acceleration and jerk';
      scale = Math.min(scale,
        settings.sourceDerivativeScale(rate * bounds.velocity,
        rate * bounds.acceleration,
        rate * bounds.jerk,
        rates[row],
        a,
        j));
    }
    return scale;
  }

  /** A straight joint move with one jerk-limited progress profile, so all motor sums remain bounded. */
  public function move(start:Array<Float>,
      goal:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>,
      sourceScale:Float = 1.0):Trajectory {
    if (!Math.isFinite(sourceScale)
      || sourceScale <= 0 || sourceScale > 1) {
      throw "Motor-space source time scale must be in (0,1]";
    }
    final bounds = progressBounds(start, goal, velocity, acceleration, jerk);
    final delta = bounds.delta;
    if (!bounds.moving) return Trajectory.fromPositionSamples([0.0, 0.01], [start, start]);
    final speed = bounds.velocity * sourceScale;
    final accel = (bounds.acceleration * sourceScale) * sourceScale;
    final jolt = ((bounds.jerk * sourceScale) * sourceScale) * sourceScale;
    final progress = Trajectory.generateStateToState({position: [0.0], velocity: [0.0], acceleration: [0.0]},
      [1.0],
      {velocity: [speed], acceleration: [accel], jerk: [jolt]});
    defer progress.dispose();
    final segments = [for (segment in progress.segments()) {
      timeFromStartNs: segment.timeFromStartNs, durationNs: segment.durationNs,
      coefficients: [for (i in 0...start.length) [for (p in 0...segment.coefficients[0].length)(p
        == 0 ? start[i] : 0.0) + delta[i] * segment.coefficients[0][p]]]
    }];
    final result = Trajectory.fromSegments(segments);
    return result;
  }

  /** Time the axes and linear motor coordinates together; return only the authored joints. */
  public function time(backend:PathTimingBackend, path:JointPathSamples, limits:PathTimingLimits):TimedPath {
    if (rows.length == 0) return backend.time(path, limits);
    final problem = augmented(path, limits);
    final timed = backend.time(problem.path, problem.limits);
    try return timed.takeSelectedJoints([for (i in 0...path.jointCount) i]);
    catch (error:Exception) {
      timed.trajectory.dispose();
      timed.releaseDistanceMap();
      throw error;
    }
  }

  /** Keep shared-drive rows in every streaming solve, selecting physical joints only after timing. */
  public function prepareStream(backend:StreamingPathTimingBackend,
      path:JointPathSamples,
      limits:PathTimingLimits,
      maximumPendingWindows:Int):PathTimingStream {
    if (rows.length == 0) return backend.prepareStream(path, limits, maximumPendingWindows);
    final problem = augmented(path, limits);
    final stream = backend.prepareStream(problem.path, problem.limits, maximumPendingWindows);
    try return stream.selectJoints([for (i in 0...path.jointCount) i]);
    catch (error:Exception) {
      stream.dispose();
      throw error;
    }
  }

  function augmented(path:JointPathSamples,
      limits:PathTimingLimits):{path:JointPathSamples, limits:PathTimingLimits} {
    if (limits.clockReserve != null) throw "Motor-space augmentation must precede the publication clock reserve";
    function augment(samples:Array<Array<Float>>):Array<Array<Float>> return [for (sample in samples)
      sample.concat([for (row in rows) dot(row,
      sample)])];
    final rowAccelerations:Array<Float> = [];
    final rowJerks:Array<Float> = [];
    for (i in 0...rows.length) {
      final a = accelerations[i], j = jerks[i];
      if (limits.maxJerk.length > 0
        && (a == null || j == null)) {
        throw 'Affine timing motor row $i needs stated acceleration and jerk limits';
      }
      rowAccelerations.push(a ?? 1e12);
      if (j != null) rowJerks.push(j);
    }
    return {
      path: JointPathSamples(path.s,
        augment(path.q),
        augment(path.qPrime),
        augment(path.qDoublePrime),
        augment(path.qDoublePrimeBefore),
        path.pieces),
      limits: PathTimingLimits(limits.maxVelocity.concat(rates),
        limits.maxAcceleration.concat(rowAccelerations),
        limits.speedCaps,
        {
          startPathSpeed: limits.startPathSpeed,
          endPathSpeed: limits.endPathSpeed,
          requireFeasiblePath: limits.requireFeasiblePath,
          maxJerk: limits.maxJerk.length == 0 ? null : limits.maxJerk.concat(rowJerks),
          jerkProvenance: limits.maxJerk.length == 0 ? null : limits.jerkProvenance.concat(jerkProvenance),
          positionBounds: limits.positionBounds.concat([for (_ in rows) {
            lower: Math.NEGATIVE_INFINITY, upper: Math.POSITIVE_INFINITY
          }])
        })
    };
  }

  /** Check polynomial extrema after lowering, including between path timing samples. */
  public function validate(trajectory:Trajectory):Void {
    if (rows.length == 0) return;
    final motors = Trajectory.fromSegments([for (segment in trajectory.segments()) {
      timeFromStartNs: segment.timeFromStartNs, durationNs: segment.durationNs,
      coefficients: [for (row in rows) [for (power in 0...segment.coefficients[0].length) dot(row,
        [for (joint in segment.coefficients) joint[power]])]]
    }]);
    defer motors.dispose();
    final limits = ValidationLimits(rows.length, Int64.ofInt(1), Int64.ofInt(0));
    for (i in 0...rows.length) {
      limits.velocity(i, rates[i]);
      final a = accelerations[i];
      final j = jerks[i];
      if (a != null) limits.acceleration(i, a);
      if (j != null) limits.jerk(i, j);
    }
    if (motors.validate(limits).hasFailure()) throw "Motor-space derivative limit exceeded";
  }
}
