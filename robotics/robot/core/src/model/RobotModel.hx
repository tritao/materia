package materia.robot.model;

import materia.robot.model.Transmission;

/** Editable static definition of a robot's links, joints, and sensors. */
class RobotModel {
  public static inline final CURRENT_VERSION:Int = 17;
  public final schemaVersion:Int = CURRENT_VERSION;
  public final links:Array<Link> = [];
  public final joints:Array<Joint> = [];
  /** Multiple actuators may address one joint through independent transmissions. */
  public final actuators:Array<Actuator> = [];
  public final brakes:Array<Brake> = [];
  /** Mechanical joint-to-joint relations, independent of actuator transmissions. */
  public final couplings:Array<JointCoupling> = [];
  /** Physical elastic networks, independent of the nominal motion equations. */
  public final elasticNetworks:Array<ElasticNetwork> = [];
  public final sensors:Array<Sensor> = [];
  /** Encoders on joints; they are read from joint positions rather than compiled into the runtime. */
  public final encoders:Array<Encoder> = [];
  /** Physical switch thresholds; readings are supplied as external digital sensors. */
  public final switches:Array<JointSwitch> = [];
  /** Explicit contacts between link collision shapes. */
  public final contactPairs:Array<ContactPair> = [];
  public final frames:Array<Frame> = [];
  public var collisionApproximation:CollisionApproximation = CollisionApproximation.BoundsBox;
  /**
   * True when the root link is a free six-DOF body, as for a legged or
   * humanoid robot, rather than a base fixed to the world. This replaces a
   * floating joint: runtime joints stay one-DOF.
   */
  public var floatingBase:Bool = false;

  public function addFrame(frame:Frame):Frame {
    frames.push(frame);
    return frame;
  }

  public function new(public final name:String) {}

  public function addLink(link:Link):Link {
    links.push(link);
    return link;
  }

  public function addJoint(joint:Joint):Joint {
    joints.push(joint);
    return joint;
  }

  public function addSwitch(contact:JointSwitch):JointSwitch {
    switches.push(contact);
    return contact;
  }

  public function addActuator(actuator:Actuator):Actuator {
    actuators.push(actuator);
    return actuator;
  }

  public function addEncoder(encoder:Encoder):Encoder {
    encoders.push(encoder);
    return encoder;
  }

  /** The sensor explicitly wired as this actuator's feedback. */
  public function encoderFor(actuator:Actuator):Null<Encoder> {
    for (encoder in encoders) {
      if (encoder.id == actuator.encoder) return encoder;
    }
    return null;
  }

  public function addCoupling(coupling:JointCoupling):JointCoupling {
    couplings.push(coupling);
    return coupling;
  }

  /** Whether joint `id` is the follower of a spring coupling (`JointCoupling.isSpring`): a belt stretches from it. */
  public function followsSpring(id:JointId):Bool {
    for (coupling in couplings) {
      if (coupling.follower == id && coupling.isSpring()) return true;
    }
    return false;
  }

  /**
   * Joint `id`'s limits, tightened by every joint that moves with it through couplings and by
   * the actuators that drive them, in `id`'s units. A lead screw's speed limit caps the axis it
   * turns with; a motor caps it at its rate through the ratios. For a sliding joint driven by
   * actuators, acceleration is also capped at their summed force, through each coupling's
   * efficiency, over the mass the joint carries plus every coupled joint's turning inertia (rotor
   * armature included) seen through the ratio. Gravity and friction are left out. A missing limit is null; zero is a stopped joint. With `steady` loads, the force left for acceleration is what the motors give
   * less their drag, the axis's rail friction and its weight (see `SteadyLoads`).
   *
   * A follower that sums several leaders (a CoreXY motor) binds each leader inside a box: the axis's
   * speed is limited to the follower's limit over the sum of the ratios' magnitudes (through chains,
   * `couplingWeight`), so every combination of moves within the per-axis limits stays inside it.
   * `motorSpaceBounds` returns the single-axis velocity and jerk envelopes instead: callers must enforce
   * the coupled motor rows in their planner and retain follower limits in the runtime. Acceleration
   * still uses the load-sharing envelope below, with torque checked against the complete drive model.
   * Each axis likewise gets only its share of such a motor's force, in proportion to its ratio.
   *
   * When `accelerationSpeed` is supplied, a constant acceleration envelope must fit
   * every motor's torque curve over [0, accelerationSpeed], rather than its zero-speed peak.
   * The speed is in this axis's units; coupled motor speed sums use the same box as velocity caps.
   */
  public function coupledLimits(id:JointId,
      ?steady:SteadyLoads,
      motorSpaceBounds:Bool = false,
      ?accelerationSpeed:Float):JointLimits {
    if (accelerationSpeed != null && (!Math.isFinite(accelerationSpeed)
      || accelerationSpeed < 0.0)) {
      throw "Acceleration envelope speed must be finite and non-negative";
    }
    final joint = [for (candidate in joints) if (candidate.id == id) candidate];
    if (joint.length != 1) throw 'Robot model has no joint "$id"';
    var own = joint[0].mechanicalLimits;
    if (own == null) own = joint[0].limits;
    final limits = own.copy();
    function tighten(current:Null<Float>,
        bound:Null<Float>):Null<Float> return if (bound == null) current else if (current == null) bound
      else Math.min(current,
      bound);
    // Each joint reached so far, how far it moves per unit of joint `id`, and the efficiency of
    // the couplings between them.
    final reached:Array<String> = [id];
    final scales:Array<Float> = [1.0];
    final efficiencies:Array<Float> = [1.0];
    // How far each joint bounds the axis's box (see above) and the share of its force the axis may use.
    final boxes:Array<Float> = [1.0];
    final shares:Array<Float> = [1.0];
    final axisWeight = couplingWeight(id, 0);
    var next = 0;
    while (next < reached.length) {
      final leader = reached[next];
      final leaderScale = scales[next];
      final leaderEfficiency = efficiencies[next];
      final leaderShare = shares[next];
      next++;
      for (coupling in couplings) {
        if (coupling.leader == leader && !reached.contains(coupling.follower)) {
          final scale = Math.abs(coupling.ratio) * leaderScale;
          var terms = 0.0;
          for (other in couplings) {
            if (other.follower == coupling.follower) terms += Math.abs(other.ratio);
          }
          final box = couplingWeight(coupling.follower, 0) / axisWeight;
          final velocityScale = motorSpaceBounds ? scale : box;
          reached.push(coupling.follower);
          scales.push(scale);
          boxes.push(box);
          shares.push(leaderShare * Math.abs(coupling.ratio) / terms);
          efficiencies.push(leaderEfficiency * coupling.efficiency);
          for (follower in joints) {
            if (follower.id == coupling.follower) {
              var mechanical = follower.mechanicalLimits;
              if (mechanical == null) mechanical = follower.limits;
              final velocity = mechanical.velocity;
              final acceleration = mechanical.maxAcceleration;
              if (velocity != null) {
                if (limits.velocity == null
                  || velocity / velocityScale <= limits.velocity) {
                  for (value in mechanical.assumptions) {
                    if (value.quantity
                      == "speed limit") {
                      EngineeringAssumptions.add(limits.assumptions,
                        value.quantity,
                        value.label);
                    }
                  }
                }
                limits.velocity = tighten(limits.velocity, velocity / velocityScale);
              }
              if (acceleration != null) limits.maxAcceleration = tighten(limits.maxAcceleration, acceleration / box);
              if (mechanical.maxJerk != null) {
                final jerkScale = motorSpaceBounds ? scale : box;
                final jerk = mechanical.requireJerk() / jerkScale;
                if (limits.maxJerk == null || jerk < limits.requireJerk()) {
                  limits.setJerk(jerk,
                    'joint "${follower.id}": ${mechanical.jerkSource}; coupling ${motorSpaceBounds ? "row" : "box"} $jerkScale');
                }
              }
            }
          }
        }
      }
    }
    var force = 0.0;
    var driven = false;
    for (actuator in actuators) {
      switch actuator.transmission {
        case SimpleTransmission(target, ratio, _):
          final index = reached.indexOf(target);
          if (index < 0) continue;
          // An actuator coordinate moves |ratio| per unit of its joint, so |ratio| * scale per unit of `id`.
          final gearing = Math.abs(ratio) * scales[index];
          final motorRate = actuator.planningRate();
          if (motorRate != null) {
            final rate = motorRate / (Math.abs(ratio) * (motorSpaceBounds ? scales[index] : boxes[index]));
            if (limits.velocity == null || rate <= limits.velocity) {
              for (value in actuator.assumptions) {
                if (value.quantity == "speed limit") {
                  EngineeringAssumptions.add(limits.assumptions,
                    value.quantity,
                    value.label);
                }
              }
              final limiter = actuator.rateLimiter();
              if (limiter != "") limits.velocityLimiter = limiter;
            }
            limits.velocity = tighten(limits.velocity, rate);
          }
          var effort = actuator.planningEffort();
          if (effort != null && accelerationSpeed != null && actuator.drive != null) {
            final speedScale = Math.abs(ratio) * (motorSpaceBounds ? scales[index] : boxes[index]);
            effort = Math.min(effort, actuator.torqueCurve().minimumTorque(accelerationSpeed * speedScale));
          }
          if (effort != null) {
            force += efficiencies[index] * actuator.efficiency * effort * gearing * shares[index];
            driven = true;
          }
      }
    }
    if (driven) limits.effort = tighten(limits.effort, force);
    if (driven && joint[0].type == JointType.Prismatic) {
      // A drive that cannot carry the steady loads has nothing left to accelerate with.
      if (steady != null) force = Math.max(steadyForce(joint[0], force, steady), 0.0);
      var inertia = carriedMass(joint[0]) + joint[0].armature;
      for (index in 1...reached.length) {
        for (follower in joints) {
          if (follower.id
            == reached[index]) {
            inertia += efficiencies[index] * turningInertia(follower) * scales[index] * scales[index];
          }
        }
      }
      limits.maxAcceleration = tighten(limits.maxAcceleration, force / inertia);
    }
    // A turning joint with no acceleration of its own whose motor is behind a gear train (a filament drive gear: its
    // motor is a follower of it) accelerates as the motor's torque, through the gears, turns what it carries and what
    // follows it. A joint its motor turns directly keeps the limits its model gives it.
    if (driven && joint[0].type != JointType.Prismatic && limits.maxAcceleration == null && reached.length > 1) {
      var inertia = turningInertia(joint[0]);
      for (index in 1...reached.length) {
        for (follower in joints) {
          if (follower.id
            == reached[index]) {
            inertia += efficiencies[index] * turningInertia(follower) * scales[index] * scales[index];
          }
        }
      }
      if (inertia > 0.0 && force > 0.0) limits.maxAcceleration = force / inertia;
    }
    return limits;
  }

  /** Materialise all drive caps from one snapshot, then fill missing follower caps from their leaders. */
  public function materializeLimits(motorSpaceBounds:Bool = false):Void {
    for (joint in joints) {
      if (joint.mechanicalLimits == null) joint.mechanicalLimits = joint.limits.copy();
    }
    final effective = [for (joint in joints) coupledLimits(joint.id, null, motorSpaceBounds)];
    for (_ in 0...couplings.length) {
      for (index in 0...joints.length) {
        var velocity = 0.0;
        var acceleration = 0.0;
        var jerk = 0.0;
        var any = false;
        var hasVelocity = true;
        var hasAcceleration = true;
        var hasJerk = true;
        final jerkTerms:Array<String> = [];
        for (coupling in couplings) {
          if (coupling.follower == joints[index].id) {
            any = true;
            final leader = [for (slot in 0...joints.length) if (joints[slot].id == coupling.leader) slot][0];
            final rate = effective[leader].velocity;
            final accel = effective[leader].maxAcceleration;
            if (rate == null) hasVelocity = false;
            else velocity += Math.abs(coupling.ratio) * rate;
            if (accel == null) hasAcceleration = false;
            else acceleration += Math.abs(coupling.ratio) * accel;
            final leaderJerk = effective[leader].maxJerk;
            if (leaderJerk == null) {
              hasJerk = false;
            }
            else {
              jerk += Math.abs(coupling.ratio) * leaderJerk;
              jerkTerms.push('|${coupling.ratio}| * ${coupling.leader}: ${effective[leader].jerkSource}');
            }
          }
        }
        if (any && hasVelocity && effective[index].velocity == null) effective[index].velocity = velocity;
        if (any
          && hasAcceleration && effective[index].maxAcceleration == null) {
          effective[index].maxAcceleration = acceleration;
        }
        // A passive follower has no independent drive rating. Its derivative
        // envelope follows the same affine coupling as its position; offsets
        // disappear and simultaneous leaders contribute absolute ratio sums.
        // Unknown nonzero leader terms stay unknown, and authored caps win.
        if (any && hasJerk && effective[index].maxJerk == null) {
          effective[index].setJerk(jerk,
            'Coupled follower ${joints[index].id}: ' + jerkTerms.join(' + '));
        }
      }
    }
    for (index in 0...joints.length) {
      joints[index].limits.velocity = effective[index].velocity;
      joints[index].limits.velocityLimiter = effective[index].velocityLimiter;
      joints[index].limits.assumptions = effective[index].assumptions;
      joints[index].limits.effort = effective[index].effort;
      joints[index].limits.maxAcceleration = effective[index].maxAcceleration;
      if (effective[index].maxJerk != null) {
        joints[index].limits.setJerk(effective[index].requireJerk(),
          effective[index].jerkSource);
      }
      else {
        joints[index].limits.clearJerk();
      }
    }
  }

  /**
   * How far a joint can move per unit of every joint that leads it moving at once the worst way: the
   * sum of its couplings' ratio magnitudes, each times its leader's weight. A joint no coupling
   * follows weighs 1.
   */
  function couplingWeight(id:JointId, depth:Int):Float {
    if (depth > couplings.length) return 1.0;
    var weight = 0.0;
    var any = false;
    for (coupling in couplings) {
      if (coupling.follower == id) {
        any = true;
        weight += Math.abs(coupling.ratio) * couplingWeight(coupling.leader, depth + 1);
      }
    }
    return any ? weight : 1.0;
  }

  /**
   * The force a sliding axis's drive has left for accelerating, N: `force` less each motor's drag
   * through its ratio, the axis's rail friction and its weight along its direction less any
   * counterbalance (the worst way, as it has to accelerate both up and down).
   */
  function steadyForce(joint:Joint, force:Float, steady:SteadyLoads):Float {
    final load = DriveLoads.basicForAxis(this, joint.id, steady);
    var left = force;
    if (load != null) {
      for (motor in load.motors) left -= motor.efficiency * motor.drag * Math.abs(motor.ratio);
      left -= load.holdingForce() + load.friction;
    }
    return left;
  }

  /** Mass of the link a joint moves and of everything mounted on it, in kg. */
  internal function carriedMass(joint:Joint):Float {
    var mass = 0.0;
    final frontier = [joint.child];
    final seen:Array<Link> = [];
    while (frontier.length > 0) {
      final link = frontier.pop();
      if (link == null || seen.contains(link)) continue;
      seen.push(link);
      mass += link.mass;
      for (candidate in joints) {
        if (candidate.parent == link) frontier.push(candidate.child);
      }
    }
    return mass;
  }

  /**
   * What accelerating `joint` moves, in its own units: for a revolute joint the moment of inertia of everything it
   * carries about its axis (kg m^2), for a prismatic joint the carried mass (kg); armature included. This is the
   * neutral-configuration inertia of the whole carried subtree: every descendant contributes its rotated tensor and
   * parallel-axis term. Simulation uses the live articulated mass matrix for acceleration feedforward.
   */
  public function turningInertia(joint:Joint):Float {
    if (joint.type == JointType.Prismatic) return carriedMass(joint) + joint.armature;
    final childFrame = jointFrame(joint.childFramePosition, joint.childFrameRotation);
    final axis = childFrame.transformVectorVec(materia.spatial.Vec3(joint.axis[0],
      joint.axis[1], joint.axis[2])).normalized();
    final origin = childFrame.translation();
    final frontier = [{link: joint.child, pose: materia.spatial.Transform3.identity()}];
    final seen:Array<Link> = [];
    var inertia = joint.armature;
    while (frontier.length > 0) {
      final entry = frontier.pop();
      if (entry == null || seen.contains(entry.link)) continue;
      seen.push(entry.link);
      final localAxis = entry.pose.rotation().conjugate().rotate(axis);
      final components = [localAxis.x, localAxis.y, localAxis.z];
      final tensor = entry.link.inertiaTensor;
      for (i in 0...3) {
        for (j in 0...3) inertia += components[i] * tensor[i * 3 + j] * components[j];
      }
      final center = entry.link.centerOfMass;
      final offset = entry.pose.transformPointVec(materia.spatial.Vec3(center[0], center[1], center[2])).sub(origin);
      final along = offset.dot(axis);
      inertia += entry.link.mass * Math.max(0.0, offset.dot(offset) - along * along);
      for (next in joints) {
        if (next.parent == entry.link) {
          frontier.push({
            link: next.child,
            pose: entry.pose.compose(jointFrame(next.parentFramePosition,
              next.parentFrameRotation)).compose(jointFrame(next.childFramePosition,
              next.childFrameRotation).inverse())
          });
        }
      }
    }
    return inertia;
  }

  static function jointFrame(position:Array<Float>,
      rotation:Array<Float>):materia.spatial.Transform3 return materia.spatial.Transform3
    .from(materia.spatial.Vec3(position[0],
    position[1],
    position[2]),
    materia.spatial.Quat(rotation[0], rotation[1], rotation[2], rotation[3]).normalized());

  public function addSensor(sensor:Sensor):Sensor {
    sensors.push(sensor);
    return sensor;
  }

  /**
   * Performs the lightweight model checks used by editors.
   *
   * Runtime creation must use `RobotRuntimeCompiler.validate(model, profile)` or `compile()`;
   * that pass also checks backend support and graph topology and returns
   * structured diagnostics.
   */
  public function validate():Array<String> {
    final errors:Array<String> = [];
    if (name == "") errors.push("robot name is empty");
    if (links.length == 0) errors.push("robot has no links");
    if (links.length > 1024) errors.push("robot exceeds the native link limit");
    if (joints.length > 512) errors.push("robot exceeds the native joint limit");
    for (joint in joints) {
      final limitError = joint.limits.validate();
      if (limitError != null) errors.push('joint ${joint.name}: $limitError');
    }
    final ids = Map<String, Bool>();
    for (actuator in actuators) {
      if (actuator == null) {
        errors.push("robot has a null actuator");
        continue;
      }
      if (ids.exists(actuator.id)) errors.push('duplicate actuator ID ${actuator.id}');
      ids.set(actuator.id, true);
      if ((actuator.maxEffort != null && (!Math.isFinite(actuator.maxEffort)
        || actuator.maxEffort < 0.0)) || (actuator.maxRate != null && (!Math.isFinite(actuator.maxRate)
        || actuator.maxRate < 0.0))) {
        errors.push('actuator ${actuator.id} has invalid limits');
      }
      if (actuator.transmission == null) {
        errors.push('actuator ${actuator.id} has no transmission');
        continue;
      }
      switch actuator.transmission {
        case SimpleTransmission(jointId, ratio, offset):
          var found = false;
          for (joint in joints) {
            if (joint.id == jointId) found = true;
          }
          if (!found) errors.push('actuator ${actuator.id} references unknown joint $jointId');
          if (!Math.isFinite(ratio) || ratio == 0.0
            || !Math.isFinite(offset)) {
            errors.push('actuator ${actuator.id} has an invalid transmission');
          }
      }
    }
    final switchIds = Map<String, Bool>();
    for (contact in switches) {
      if (contact == null) {
        errors.push("robot has a null switch");
        continue;
      }
      if (switchIds.exists(contact.id)) errors.push('duplicate switch ID ${contact.id}');
      switchIds.set(contact.id, true);
      var onJoint = false;
      var mounted = false;
      for (joint in joints) {
        if (joint.id == contact.joint) onJoint = true;
      }
      for (frame in frames) {
        if (frame.id == contact.frameId) mounted = true;
      }
      if (!onJoint) errors.push('switch ${contact.id} references unknown joint ${contact.joint}');
      if (!mounted) errors.push('switch ${contact.id} references unknown frame ${contact.frameId}');
      if (contact.driveJoint != null) {
        var drive = false;
        for (joint in joints) {
          if (joint.id == contact.driveJoint) drive = true;
        }
        if (!drive) errors.push('switch ${contact.id} references unknown drive joint ${contact.driveJoint}');
      }
    }
    final encoderIds = Map<String, Bool>();
    for (encoder in encoders) {
      if (encoder == null) {
        errors.push("robot has a null encoder");
        continue;
      }
      if (encoderIds.exists(encoder.id)) errors.push('duplicate encoder ID ${encoder.id}');
      encoderIds.set(encoder.id, true);
      var onJoint = false;
      for (joint in joints) {
        if (joint.id == encoder.joint) onJoint = true;
      }
      if (!onJoint) errors.push('encoder ${encoder.id} references unknown joint ${encoder.joint}');
    }
    for (actuator in actuators) {
      if (actuator != null && actuator.encoder != "" && !encoderIds.exists(actuator.encoder))
        errors.push('actuator ${actuator.id} references unknown encoder ${actuator.encoder}');
    }
    final couplingIds = Map<String, Bool>();
    final pairs = Map<String, Bool>();
    for (coupling in couplings) {
      if (coupling == null) {
        errors.push("robot has a null joint coupling");
        continue;
      }
      if (couplingIds.exists(coupling.id)) errors.push('duplicate joint coupling ID ${coupling.id}');
      couplingIds.set(coupling.id, true);
      final pair = coupling.follower + "\n" + coupling.leader;
      if (pairs.exists(pair)) errors.push('joint ${coupling.follower} is coupled to ${coupling.leader} more than once');
      pairs.set(pair, true);
      var hasLeader = false;
      var hasFollower = false;
      for (joint in joints) {
        if (joint.id == coupling.leader) hasLeader = true;
        if (joint.id == coupling.follower) hasFollower = true;
      }
      try coupling.validateStiffnessLaw(joints) catch (error:Exception) errors.push('$error');
      if (!hasLeader || !hasFollower) errors.push('joint coupling ${coupling.id} references an unknown joint');
    }
    final networkIds = Map<String, Bool>();
    final networkOwners = Map<String, String>();
    for (network in elasticNetworks) {
      if (network == null) {
        errors.push("robot has a null elastic network");
        continue;
      }
      if (networkIds.exists(network.id)) errors.push('duplicate elastic network ID ${network.id}');
      networkIds.set(network.id, true);
      try {
        network.validate(joints, couplings);
        for (owner in network.couplings) {
          if (networkOwners.exists(owner)) errors.push('coupling $owner belongs to more than one elastic network');
          networkOwners.set(owner, network.id);
        }
      } catch (error:Exception) errors.push('$error');
    }
    final cycle = JointCoupling.cycleThrough(couplings);
    if (cycle != null) errors.push('joint $cycle depends on itself through its couplings');
    if (errors.length == 0) {
      final uncontrolled = DriveLoads.uncontrolledModelAxes(this);
      if (uncontrolled.length > 0)
        errors.push('under-actuated coupled axes: ${uncontrolled.join(", ")}; bind independent motors before solving shared stiffness');
    }
    return errors;
  }
}
