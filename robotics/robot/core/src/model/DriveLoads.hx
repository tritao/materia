package materia.robot.model;

import materia.robot.model.EngineeringAssumptions.QuantityAssumption;

/** One motor's place in the drive of an axis: how the axis's motion and force reach its rotor. */
class MotorLoad {
  /** The joint the motor's transmission drives. */
  public final joint:JointId;
  /** Motor coordinate (rotor radians for a stepper or servo) per unit of the axis, signed. */
  public final ratio:Float;
  /** Share of power the couplings between the axis and the motor pass on. */
  public final efficiency:Float;
  /** Inertia that turns with the motor alone: its rotor and the body it is on, kg m². */
  public final rotorInertia:Float;
  /** Constant torque the couplings' drag adds at the motor while it turns, N m. */
  public final drag:Float;
  /** Share of the axis's force this motor carries, from what each could deliver. */
  public var share:Float = 1.0;
  /** Rotor-coordinate spring and lost motion; zero stiffness states a rigid path. */
  public var stiffness:Float = 0.0;
  public var backlash:Float = 0.0;
  public var assumed:Array<String> = [];
  public var assumptions:Array<QuantityAssumption> = [];

  public function new(public final actuator:Actuator, joint:JointId, ratio:Float, efficiency:Float, rotorInertia:Float,
      drag:Float) {
    this.joint = joint;
    this.ratio = ratio;
    this.efficiency = efficiency;
    this.rotorInertia = rotorInertia;
    this.drag = drag;
  }
}

/**
 * What an axis (a joint no other joint leads) asks of its motors: the mass and inertia it moves,
 * the steady loads on it (gravity, friction) and how stiff and loose its drive is. Built by
 * `DriveLoads.of`; the plan check turns it into torque along a plan.
 */
class AxisLoad {
  /** True for a sliding axis, whose force is in N and acceleration in m/s². */
  public final sliding:Bool;
  /**
   * What accelerating the axis moves, in kg (kg m² for a turning axis): the mass the joint carries
   * plus the turning inertia of every coupled joint that is not a motor (idlers and the like),
   * reflected through the couplings.
   */
  public final mass:Float;
  /** Force needed to hold the axis against gravity along its positive direction, N; zero when it is not sliding. */
  public final gravityForce:Float;
  /** True when a turning joint between the base and the axis makes its direction in the world unknown, so gravity is a worst case. */
  public final gravityWorstCase:Bool;
  /**
   * Constant force the axis's joints' bias forces (counterbalances) put on it along its positive direction, N (N m for
   * a turning axis), through the couplings: what the drive need not supply against `gravityForce`.
   */
  public var biasForce:Float = 0.0;
  public final motors:Array<MotorLoad> = [];
  /** Stiffness of the axis's drive against force on the axis, N/m; 0 when rigid. */
  public var stiffness:Float = 0.0;
  public var elastic:Null<DriveCompliance> = null;
  /** Lost motion on reversal at the axis, in its units, summed along the drive. */
  public var backlash:Float = 0.0;
  /** Assumptions along the axis's motor paths, with duplicates removed. */
  public var assumed:Array<String> = [];
  public var assumptions:Array<QuantityAssumption> = [];
  /** Running friction of the axis, in N: the joint's own dry friction, or the assumed rail drag of a sliding axis. */
  public final friction:Float;

  public function new(public final axis:JointId,
      sliding:Bool, mass:Float, gravityForce:Float, gravityWorstCase:Bool, friction:Float) {
    this.sliding = sliding;
    this.mass = mass;
    this.gravityForce = gravityForce;
    this.gravityWorstCase = gravityWorstCase;
    this.friction = friction;
  }

  /**
   * Size of the steady force the drive holds the axis against, N: gravity less the bias forces, or with gravity's
   * direction unknown the worse of its two senses.
   */
  public function holdingForce():Float
    return gravityWorstCase ? Math.abs(gravityForce) + Math.abs(biasForce) : Math.abs(gravityForce - biasForce);

  /** Largest emitted motor step reflected into this axis's units; zero when it has no steppers. */
  public function stepResolution():Float {
    var resolution = 0.0;
    for (motor in motors) {
      final actuator = motor.actuator;
      final microsteps = actuator.microsteps;
      if (actuator.fullStepsPerRevolution > 0.0
        && microsteps != null && microsteps > 0) {
        resolution = Math.max(resolution,
          2.0 * Math.PI / (actuator.fullStepsPerRevolution * microsteps * Math.abs(motor.ratio)));
      }
    }
    return resolution;
  }

  /** Representative of a measured planning start at an authored stop. Nearest-step
   * emission can straddle the stop by half a step. Only that cell is represented
   * by the stop; observations, travel bounds and commanded targets are unchanged.
   * Values beyond the cell are returned unchanged so normal travel checks reject
   * them. An axis without declared steps has no admission cell. */
  public function planningStartAtStop(value:Float, lower:Float, upper:Float):Float {
    final halfStep = 0.5 * stepResolution();
    if (value < lower && lower - value <= halfStep) return lower;
    if (value > upper && value - upper <= halfStep) return upper;
    return value;
  }

  /**
   * Force the whole drive must put on the axis, N: inertia, gravity and the resisting forces
   * `resisting` (friction, cutting), which oppose `velocity`.
   */
  public function force(velocity:Float, acceleration:Float, resisting:Float):Float {
    final held = gravityForce;
    var push = mass * acceleration + held - biasForce;
    final direction = if (velocity > 1e-12) 1.0 else if (velocity < -1e-12) -1.0 else if (acceleration >= 0.0) 1.0 else
      -1.0;
    // With no known direction for gravity, take it in the sense that asks most of the drive.
    if (gravityWorstCase) push = mass * acceleration - biasForce + (push >= 0.0 ? Math.abs(held) : -Math.abs(held));
    return push + direction * resisting;
  }

  /**
   * Torque `motor` must give at its rotor, N m (signed like its own motion): its share of the axis
   * force through the ratio and the couplings' efficiency, its rotor's inertia times its
   * acceleration, and drag. A load that drives the motor (braking) passes through the couplings'
   * efficiency the other way.
   */
  public function motorTorque(motor:MotorLoad, velocity:Float, acceleration:Float, resisting:Float):Float {
    final speed = motor.ratio * velocity;
    final drag = if (speed > 1e-12) motor.drag else if (speed < -1e-12) -motor.drag else 0.0;
    return motorTorqueWithoutDrag(motor, velocity, acceleration, resisting) + drag;
  }

  /**
   * As `motorTorque`, less drag. A motor that serves several axes (CoreXY) takes the sum of this
   * over its axes, and one drag in the direction of its total motion.
   */
  public function motorTorqueWithoutDrag(motor:MotorLoad, velocity:Float, acceleration:Float, resisting:Float):Float {
    final load = force(velocity, acceleration, resisting);
    final perUnit = motor.share * load / motor.ratio;
    final motoring = load * velocity >= 0.0;
    final transmitted = motoring ? perUnit / motor.efficiency : perUnit * motor.efficiency;
    return motor.rotorInertia * motor.ratio * acceleration + transmitted;
  }
}

/**
 * The axes of a model that actuators drive, through couplings or directly, with what each asks of
 * them. A joint is an axis when no coupling leads to it as a follower. Joint frames are taken in
 * a world whose +Z is up; an axis whose direction depends on a turning joint is treated as worst
 * case for gravity.
 */
class DriveLoads {
  public static inline final GRAVITY = 9.80665;

  /** The load on axis `id`, or null when it is not an axis or no actuator drives it. */
  public static function forAxis(model:RobotModel, id:JointId, ?steady:SteadyLoads):Null<AxisLoad> {
    for (load in of(model, steady)) {
      if (load.axis == id) return load;
    }
    return null;
  }

  /** Axis displacement reserved around a rapid, metres for Cartesian axes.
   * The absolute compliance matrix maps worst inertial/steady forces to travel. For damping zeta < 1 the L1 gain of
   * the spring's impulse response is coth(pi*zeta/(2*sqrt(1-zeta^2))); unlike a single-step overshoot this also covers
   * repeated bounded acceleration reversals. Motor holds add their series displacement; a pulse adds its resolution.
   */
  public static function rapidDisplacement(model:RobotModel, axes:Array<String>, ?steady:SteadyLoads):Array<Float> {
    final loads = of(model, steady, axes);
    final connected = Map<String, Bool>();
    for (axis in axes) connected.set(axis, true);
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in model.couplings) {
        if (connected.exists(coupling.leader) != connected.exists(coupling.follower)) {
          connected.set(coupling.leader, true);
          connected.set(coupling.follower, true);
          changed = true;
        }
      }
    }
    var damping = 1.0;
    for (coupling in model.couplings) {
      if (coupling.stiffness > 0.0
        && connected.exists(coupling.leader)) {
        damping = Math.min(damping,
          coupling.dampingRatio);
      }
    }
    if (!(damping > 0.0)) throw "An undamped compliant drive has no finite rapid displacement bound";
    final decay = damping < 1.0 ? Math.exp(-Math.PI * damping / Math.sqrt(1.0 - damping * damping)) : 0.0;
    final gain = (1.0 + decay) / (1.0 - decay);
    final forces = [for (load in loads) load.mass * model.coupledLimits(load.axis,
      steady).requireAcceleration() + load.holdingForce() + load.friction];
    final holds = Map<String, Null<MotorHold>>();
    for (load in loads) {
      for (motor in load.motors) {
        if (!holds.exists(motor.actuator.id))
          holds.set(motor.actuator.id, MotorHold.of(model, motor.actuator));
      }
    }
    return [for (id in axes) {
      var index = -1;
      for (i in 0...loads.length) {
        if (loads[i].axis == id) index = i;
      }
      if (index < 0) throw 'Rapid axis "$id" has no motor load';
      final load = loads[index];
      var displacement = load.backlash + load.stepResolution();
      var hold = 0.0;
      var holdForce = forces[index];
      final acceleration = model.coupledLimits(load.axis, steady).requireAcceleration();
      final elastic = load.elastic;
      if (elastic != null) {
        for (column in 0...loads.length) {
          displacement += gain
            * Math.abs(elastic.compliance[index][column]) * forces[column];
        }
      }
      for (motor in load.motors) {
        final spring = holds.get(motor.actuator.id);
        if (spring == null) continue;
        // MotorHold is already in shaft-joint coordinates, including the actuator
        // gearbox and its declared series spring. Reflect only the remaining path.
        final transmissionRatio = switch motor.actuator.transmission {
          case SimpleTransmission(_, ratio, _): ratio;
        };
        final ratio = motor.ratio / transmissionRatio;
        hold += spring.stiffness * ratio * ratio;
        // A directly actuated axis already includes its rotor in load.mass.
        if (motor.joint != load.axis)
          holdForce += motor.rotorInertia * motor.ratio * motor.ratio * acceleration;
        holdForce += Math.abs(motor.drag * motor.ratio);
      }
      if (hold > 0.0) displacement += holdForce / hold;
      displacement;
    }];
  }

  /** Steady force needs this axis's drag and gravity, not a shared stiffness inversion. */
  public static function basicForAxis(model:RobotModel, id:JointId, ?steady:SteadyLoads):Null<AxisLoad> {
    for (joint in model.joints) {
      if (joint.id == id) {
        return axisLoad(model,
          joint,
          steady ?? SteadyLoads());
      }
    }
    return null;
  }

  public static function of(model:RobotModel,
      ?steady:SteadyLoads,
      ?axisIds:Array<String>,
      ?stiffness:(JointCoupling) -> Float):Array<AxisLoad> {
    final result = basic(model, steady, stiffness);
    if (result.length > 0) {
      final elastic = DriveCompliance(result, model, null, stiffness);
      if (axisIds != null) {
        final selected = [for (load in result) if (axisIds.contains(load.axis)) load];
        DriveCompliance.project(elastic, result, selected);
        return selected;
      }
    }
    return result;
  }

  /** Physical-pose stiffness for inspection/calibration; the default of() uses the certified minimum for planning. */
  public static function atPosition(model:RobotModel,
      position:(String) -> Float,
      ?steady:SteadyLoads,
      ?axes:Array<String>):Array<AxisLoad> return of(model,
    steady,
    axes,
    coupling -> coupling.stiffnessLaw?.at(position) ?? coupling.stiffness);

  /** Stiffest envelope, paired with of()'s softest envelope when validating a fixed shaper over travel. */
  public static function stiffest(model:RobotModel, ?steady:SteadyLoads, ?axes:Array<String>):Array<AxisLoad> {
    final maxima = Map<String, Float>();
    for (coupling in model.couplings) {
      if (coupling.stiffnessLaw != null) {
        final range = coupling.stiffnessLaw.range(id -> {
          for (joint in model.joints) {
            if (joint.id == id) {
              return {
                lower: joint.limits.lower - joint.limits.overtravel,
                upper: joint.limits.upper + joint.limits.overtravel
              };
            }
          }
          throw 'Unknown stiffness joint "$id"';
        });
        maxima.set(coupling.id, range.maximum);
      }
    }
    return of(model,
      steady,
      axes,
      coupling -> maxima.exists(coupling.id) ? maxima.get(coupling.id) : coupling.stiffness);
  }

  /** Build force loads and their motor Jacobian without solving elasticity. */
  public static function basic(model:RobotModel,
      ?steady:SteadyLoads, ?stiffness:(JointCoupling) -> Float):Array<AxisLoad> {
    final loads = steady ?? SteadyLoads();
    final followers = Map<String, Bool>();
    for (coupling in model.couplings) followers.set(coupling.follower, true);
    final result:Array<AxisLoad> = [];
    for (joint in model.joints) {
      if (followers.exists(joint.id)) continue;
      final load = axisLoad(model, joint, loads, stiffness);
      if (load != null) result.push(load);
    }
    return result;
  }

  /** Structural controllability needs ratios alone, never force ratings or an elastic inversion. */
  public static function uncontrolledModelAxes(model:RobotModel):Array<String> {
    final followers = Map<String, Bool>();
    for (coupling in model.couplings) followers.set(coupling.follower, true);
    final axes:Array<AxisLoad> = [];
    for (joint in model.joints) {
      if (!followers.exists(joint.id)) {
        final load = AxisLoad(joint.id, joint.type == JointType.Prismatic, 0, 0, false, 0);
        for (actuator in model.actuators) {
          switch actuator.transmission {
            case SimpleTransmission(target, transmissionRatio, _):
              final ratio = transmissionRatio * derivative(model, target, joint.id);
              if (ratio != 0.0) load.motors.push(MotorLoad(actuator, target, ratio, 1, 0, 0));
          }
        }
        if (load.motors.length > 0) axes.push(load);
      }
    }
    return uncontrolledAxes(axes);
  }

  /** Axes whose motor-coordinate Jacobian has insufficient independent rows. */
  public static function uncontrolledAxes(loads:Array<AxisLoad>):Array<String> {
    final rows:Array<Array<Float>> = [];
    final motors:Array<String> = [];
    for (load in loads) {
      for (motor in load.motors) {
        if (!motors.contains(motor.actuator.id)) {
          motors.push(motor.actuator.id);
        }
      }
    }
    for (id in motors) {
      final row = [for (_ in loads) 0.0];
      for (axis in 0...loads.length) {
        for (motor in loads[axis].motors) {
          if (motor.actuator.id
            == id) {
            row[axis] = motor.ratio;
          }
        }
      }
      rows.push(row);
    }
    final pivoted:Array<Bool> = [for (_ in loads) false];
    var rank = 0;
    for (column in 0...loads.length) {
      var pivot = -1;
      for (row in rank...rows.length) {
        if (Math.abs(rows[row][column]) > 1e-10) {
          pivot = row;
          break;
        }
      }
      if (pivot < 0) continue;
      final swap = rows[rank];
      rows[rank] = rows[pivot];
      rows[pivot] = swap;
      final scale = rows[rank][column];
      for (at in column...loads.length) rows[rank][at] /= scale;
      for (row in rank + 1...rows.length) {
        final factor = rows[row][column];
        for (at in column...loads.length) rows[row][at] -= factor * rows[rank][at];
      }
      pivoted[column] = true;
      rank++;
      if (rank == rows.length) break;
    }
    return [for (axis in 0...loads.length) if (!pivoted[axis]) loads[axis].axis];
  }

  /** A summed follower includes every upstream path, even when two paths reach the same joint. */
  static function derivative(model:RobotModel, joint:JointId, axis:JointId):Float {
    if (joint == axis) return 1.0;
    var result = 0.0;
    for (coupling in model.couplings) {
      if (coupling.follower == joint) {
        result += coupling.ratio * derivative(model,
          coupling.leader,
          axis);
      }
    }
    return result;
  }

  static function axisLoad(model:RobotModel,
      axis:Joint, steady:SteadyLoads, ?stiffness:(JointCoupling) -> Float):Null<AxisLoad> {
    final reached:Array<Joint> = [axis];
    final ratios:Array<Float> = [1.0];
    final efficiencies:Array<Float> = [1.0];
    // Compliance at the axis, axis units per N, and backlash in axis units, accumulated along the path.
    final compliance:Array<Float> = [0.0];
    final backlash:Array<Float> = [0.0];
    final drag:Array<Float> = [0.0];
    final assumed:Array<Array<String>> = [[]];
    final quantities:Array<Array<QuantityAssumption>> = [[]];
    var next = 0;
    while (next < reached.length) {
      final leader = reached[next];
      final leaderRatio = ratios[next];
      final at = next++;
      for (coupling in model.couplings) {
        if (coupling.leader == leader.id) {
          var follower:Null<Joint> = null;
          for (candidate in model.joints) {
            if (candidate.id == coupling.follower) follower = candidate;
          }
          if (follower == null || reached.contains(follower)) continue;
          final ratio = derivative(model, follower.id, axis.id);
          if (ratio == 0.0) continue;
          reached.push(follower);
          final labels = assumed[at].copy();
          for (label in coupling.assumed) {
            if (!labels.contains(label)) labels.push(label);
          }
          assumed.push(labels);
          final fields = quantities[at].copy();
          EngineeringAssumptions.merge(fields, coupling.assumptions);
          quantities.push(fields);
          ratios.push(ratio);
          efficiencies.push(efficiencies[at] * coupling.efficiency);
          // Stiffness is at the coupling's leader, which moves |leaderRatio| per unit of the axis.
          final leaderScale = Math.abs(leaderRatio);
          final value = stiffness == null ? coupling.stiffness : stiffness(coupling);
          final soft = value > 0.0;
          compliance.push(compliance[at] + (soft ? 1.0 / (value * leaderScale * leaderScale) : 0.0));
          backlash.push(backlash[at] + coupling.backlash / leaderScale);
          // Drag is in the follower's units; further down the chain it reaches the motor through the ratios.
          drag.push(drag[at] * Math.abs(coupling.ratio) + coupling.drag);
        }
      }
    }
    final motors:Array<MotorLoad> = [];
    final motorJoints:Array<Joint> = [];
    var total = 0.0;
    for (actuator in model.actuators) {
      // Process-owned axes receive effort from a valve or spindle channel, not
      // from the trajectory planner's motor budget.
      if (actuator.processVelocity != null || (actuator.drive != null && actuator.drive.cylinder() != null)) continue;
      switch actuator.transmission {
        case SimpleTransmission(target, transmissionRatio, _):
          var index = -1;
          for (candidate in 0...reached.length) {
            if (reached[candidate].id == target) index = candidate;
          }
          if (index < 0) continue;
          final motorRatio = transmissionRatio * ratios[index];
          if (motorRatio == 0.0) continue;
          // The axis already carries its output link and reflected armature.
          // Only a separately coupled shaft contributes additional inertia here,
          // converted from shaft coordinates to the actuator's coordinates.
          final rotorInertia = index == 0
            ? 0.0 : model.turningInertia(reached[index]) / (transmissionRatio * transmissionRatio);
          final motor = MotorLoad(actuator,
            target,
            motorRatio,
            efficiencies[index] * actuator.efficiency,
            rotorInertia,
            drag[index] / (Math.abs(transmissionRatio) * actuator.efficiency)) {
              stiffness = compliance[index] > 0.0 ? 1.0 / (compliance[index] * motorRatio * motorRatio) : 0.0,
              backlash = backlash[index] * Math.abs(motorRatio),
              assumed = assumed[index].copy(),
              assumptions = quantities[index].copy()
            };
          EngineeringAssumptions.merge(motor.assumptions, actuator.assumptions);
          for (label in actuator.assumed) {
            if (!motor.assumed.contains(label)) motor.assumed.push(label);
          }
          motors.push(motor);
          motorJoints.push(reached[index]);
          total += efficiencies[index] * actuator.efficiency * actuator.requireEffort() * Math.abs(motorRatio);
      }
    }
    if (motors.length == 0) return null;
    for (motor in motors) {
      motor.share = total
        > 0.0 ? motor.efficiency * motor.actuator.requireEffort() * Math.abs(motor.ratio) / total : 1.0 / motors.length;
    }
    final sliding = axis.type == JointType.Prismatic;
    var mass = sliding ? model.carriedMass(axis) + axis.armature : model.turningInertia(axis);
    // Coupled joints that no motor turns are inertia on the axis, through their own couplings.
    for (index in 1...reached.length) {
      if (!motorJoints.contains(reached[index])) {
        mass += efficiencies[index] * model.turningInertia(reached[index]) * ratios[index] * ratios[index];
      }
    }
    var gravityForce = 0.0;
    var worst = false;
    if (sliding) {
      final along = gravityAlong(model, axis);
      final carried = model.carriedMass(axis);
      if (along == null) {
        worst = true;
        gravityForce = carried * steady.gravity;
      } else {
        gravityForce = carried * steady.gravity * along;
      }
    }
    var passiveDrag = 0.0;
    for (index in 1...reached.length) {
      if (!motorJoints.contains(reached[index])) {
        var jointDrag = 0.0;
        for (coupling in model.couplings) {
          if (coupling.follower == reached[index].id) {
            jointDrag = Math.max(jointDrag,
              coupling.drag);
          }
        }
        passiveDrag += jointDrag * Math.abs(ratios[index]);
      }
    }
    final load = AxisLoad(axis.id, sliding, mass, gravityForce, worst, steady.friction(axis) + passiveDrag);
    // A bias force on a coupled joint reaches the axis through its ratio (virtual work: F = sum f_j dq_j/dq).
    for (index in 0...reached.length) load.biasForce += reached[index].biasForce * ratios[index];
    for (index in 1...reached.length) {
      if (!motorJoints.contains(reached[index])) {
        for (value in quantities[index]) {
          if (value.quantity == "drag") {
            EngineeringAssumptions.add(load.assumptions, value.quantity, value.label);
            for (motor in motors) EngineeringAssumptions.add(motor.assumptions, value.quantity, value.label);
          }
        }
      }
    }
    for (motor in motors) {
      load.motors.push(motor);
      EngineeringAssumptions.merge(load.assumptions, motor.assumptions);
      for (label in motor.assumed) {
        if (!load.assumed.contains(label)) load.assumed.push(label);
      }
    }
    if (sliding && axis.frictionLoss <= 0.0) EngineeringAssumptions.add(load.assumptions, "drag", "rail drag");
    if (sliding && axis.frictionLoss <= 0.0) {
      for (motor in motors) {
        EngineeringAssumptions.add(motor.assumptions,
          "drag",
          "rail drag");
      }
    }
    std.Comparison.sort(load.assumed);
    return load;
  }

  /**
   * The axis's direction along world +Z (the cosine), when every joint above it keeps its
   * orientation (fixed or sliding); null when a turning joint makes it unknown.
   */
  static function gravityAlong(model:RobotModel, axis:Joint):Null<Float> {
    final path:Array<Joint> = [];
    var link = axis.parent;
    var guard = 0;
    while (guard++ < 4096) {
      var above:Null<Joint> = null;
      for (candidate in model.joints) {
        if (candidate.child == link) above = candidate;
      }
      if (above == null) break;
      path.push(above);
      link = above.parent;
    }
    // Orientation of the parent link in the world, from the root: each joint turns the frame by the
    // parent frame's rotation then the inverse of the child frame's rotation.
    var rotation = [0.0, 0.0, 0.0, 1.0];
    var index = path.length - 1;
    while (index >= 0) {
      final joint = path[index--];
      if (joint.type != JointType.Prismatic && joint.type != JointType.Fixed) return null;
      rotation = multiply(multiply(rotation, joint.parentFrameRotation), conjugate(joint.childFrameRotation));
    }
    final direction = rotate(multiply(rotation, axis.parentFrameRotation), axis.axis);
    final length = Math.sqrt(direction[0] * direction[0] + direction[1] * direction[1] + direction[2] * direction[2]);
    return length > 0.0 ? direction[2] / length : null;
  }

  static function multiply(a:Array<Float>, b:Array<Float>):Array<Float> return [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
  ];

  static function conjugate(q:Array<Float>):Array<Float> return [-q[0], -q[1], -q[2], q[3]];

  static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    final tx = 2 * (y * v[2] - z * v[1]);
    final ty = 2 * (z * v[0] - x * v[2]);
    final tz = 2 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + (y * tz - z * ty), v[1] + w * ty + (z * tx - x * tz), v[2] + w * tz + (x * ty - y * tx)];
  }
}
