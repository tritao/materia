package materia.machine.motion.transmission;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;

typedef BeltConnectorRef = {
  var instanceId:String;
  var connectorName:String;
}

typedef BeltPath = {
  var belt:String;
  @:optional var clamp:Null<BeltConnectorRef>;
  var wraps:Array<BeltConnectorRef>;
}

/** Joints and pulley occurrences linked by a belt reduction stage. */
typedef BeltReductionEnds = {
  leader:String,
  follower:String,
  driver:String,
  driven:String
}

/** Elastic energy in the two paths from an attached clamp to the held driving pulley. */
class BeltStretch {
  /** Two loaded pulley attachments, with every intermediate wrap free to turn. */
  public static function reduction(belt:TimingBelt,
      path:BeltPath,
      ends:BeltReductionEnds,
      mechanical:AssemblyDefinition,
      relation:TransmissionRelation,
      ?context:BeltPoseContext):Float {
    if (context == null) context = BeltPoseContext(mechanical);
    context.reset();
    final definition = context.definition;
    final state = context.state;
    final posed = posedBelt(belt, path, state);
    if (Math.abs(posed.length - belt.length)
      > 1e-4) {
      throw TransmissionDesignError("Belt length does not match its wrap attachments");
    }
    final first = wrapIndex(path, ends.driver);
    final second = wrapIndex(path, ends.driven);
    final contact = contactDirection(belt, first, second);
    if (relation.ratio * contact
      < 0) {
      throw TransmissionDesignError('Belt "${path.belt}" Sense disagrees with its pulley contact sides');
    }
    final driverSign = axisSign(definition, state, path.belt, ends.leader, ends.driver);
    final drivenSign = axisSign(definition, state, path.belt, ends.follower, ends.driven);
    relation.ratio = Math.abs(relation.ratio) * contact * driverSign * drivenSign;
    final paths = posed.freePaths(first, second);
    final radius = posed.wraps()[first].radius;
    return energy(belt.cordRigidityPerWidth() * belt.width, paths, radius, -radius) / 1000;
  }

  /** Relative pulley direction about the belt normal, from its physical contact sides. */
  public static function contactDirection(belt:TimingBelt,
      first:Int, second:Int):Int return belt.wraps()[first].side * belt.wraps()[second].side;

  public static function energy(ea:Float, lengths:Array<Float>, da:Float, db:Float):Float return spanStiffness(ea,
    lengths[0]) * da * da + spanStiffness(ea,
    lengths[1]) * db * db;

  /** Axial spring of one free belt span, shared by clamp and rotary drives. */
  public static function spanStiffness(ea:Float, length:Float):Float {
    if (!(ea > 0) || !(length > 0) || !Math.isFinite(length))
      throw TransmissionDesignError("Belt span needs positive cord rigidity and free length");
    return ea / length;
  }

  /** Exact affine span geometry for straight Cartesian clamp travel. Unsupported changing wrap geometry is refused. */
  public static function law(belt:TimingBelt,
      path:BeltPath,
      leader:String,
      pulley:String,
      mechanical:AssemblyDefinition,
      ?context:BeltPoseContext):Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring> {
    if (context == null) context = BeltPoseContext(mechanical);
    context.reset();
    final state = context.state;
    final anchor = wrapIndex(path, pulley);
    final neutral = posedBelt(belt, path, state);
    if (Math.abs(neutral.length - belt.length)
      > 1e-4) {
      throw TransmissionDesignError("Belt length does not match its wrap attachments");
    }
    final phase = neutral.anchorPhase(anchor);
    final baseline = lengths(neutral, path, state, anchor, phase);
    final gradients:Array<{joint:String, zero:Float, lower:Float, upper:Float, a:Float, b:Float}> = [];
    for (joint in mechanical.joints) {
      if (joint.role == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree
        && joint.type == AssemblyJointType.Prismatic) {
        context.reset();
        state.setJoint(joint.id, joint.defaultValue + 1.0);
        final plus = lengths(posedBelt(belt, path, state), path, state, anchor, phase);
        context.reset();
        state.setJoint(joint.id, joint.defaultValue - 1.0);
        final minus = lengths(posedBelt(belt, path, state), path, state, anchor, phase);
        final a = (plus[0] - minus[0]) * 0.5;
        final b = (plus[1] - minus[1]) * 0.5;
        if (Math.abs(a) < 1e-7 && Math.abs(b) < 1e-7) continue;
        if (Math.abs(a - Math.round(a)) > 1e-7 || Math.abs(b - Math.round(b))
          > 1e-7) {
          throw TransmissionDesignError('Moving belt spans need affine Cartesian geometry for joint "${joint.id}"');
        }
        if (joint.limits.lower == null || joint.limits.upper
          == null) {
          throw TransmissionDesignError('Cannot certify belt stiffness without limits for joint "${joint.id}"');
        }
        final overtravel = joint.limits.overtravel ?? 0.0;
        gradients.push({
          joint: joint.id,
          zero: joint.defaultValue,
          lower: joint.limits.lower - overtravel,
          upper: joint.limits.upper + overtravel,
          a: Math.round(a),
          b: Math.round(b)
        });
      }
    }
    if (gradients.length > 5) throw TransmissionDesignError("Belt span law has too many moving coordinates");
    var poses:Array<Array<Float>> = [[]];
    for (coordinate in gradients) {
      final next:Array<Array<Float>> = [];
      for (pose in poses) {
        for (q in [coordinate.lower,
          (coordinate.lower + coordinate.upper) * 0.5, coordinate.upper]) {
          next.push(pose.concat([q]));
        }
      }
      poses = next;
    }
    for (pose in poses) {
      context.reset();
      final expected = baseline.copy();
      for (index in 0...gradients.length) {
        final coordinate = gradients[index];
        state.setJoint(coordinate.joint, pose[index]);
        expected[0] += coordinate.a * (pose[index] - coordinate.zero);
        expected[1] += coordinate.b * (pose[index] - coordinate.zero);
      }
      final actual = lengths(posedBelt(belt, path, state), path, state, anchor, phase);
      for (index in 0...2) {
        if (Math.abs(actual[index] - expected[index])
          > 1e-6) {
          throw TransmissionDesignError("Belt free paths are not affine over their declared travel");
        }
      }
    }
    var derivative = [0.0, 0.0];
    for (coordinate in gradients) {
      if (coordinate.joint == leader) derivative = [coordinate.a, coordinate.b];
    }
    final ea = belt.cordRigidityPerWidth() * belt.width;
    final result:Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring> = [];
    for (index in 0...2) {
      if (derivative[index] != 0.0) {
        final scale = ea * derivative[index] * derivative[index];
        var constant = baseline[index];
        final terms:Array<materia.assembly.AssemblyDefinition.AssemblyComplianceCoordinate> = [];
        for (coordinate in gradients) {
          final gradient = index == 0 ? coordinate.a : coordinate.b;
          constant -= gradient * coordinate.zero;
          if (gradient != 0.0) terms.push({joint: coordinate.joint, coefficient: gradient / scale});
        }
        result.push({compliance: constant / scale, coordinates: terms});
      }
    }
    context.reset();
    if (result.length == 0) throw TransmissionDesignError("The belt's spans do not resist its carriage");
    return result;
  }

  public static function wrapIndex(path:BeltPath, member:String):Int {
    var found = -1;
    for (index in 0...path.wraps.length) {
      if (path.wraps[index].instanceId == member) {
        if (found >= 0) throw TransmissionDesignError('Pulley "$member" appears twice on its belt');
        found = index;
      }
    }
    if (found < 0) throw TransmissionDesignError('Belt "${path.belt}" has no attachment for pulley "$member"');
    return found;
  }

  /** Positive joint rotation as seen about the belt-plane normal. */
  public static function axisSign(definition:AssemblyDefinition,
      state:AssemblyState,
      belt:String,
      jointId:String,
      pulley:String):Float {
    var axis:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
    for (joint in definition.joints) {
      if (joint.id == jointId) axis = joint;
    }
    if (axis == null || (axis.type != AssemblyJointType.Revolute && axis.type != AssemblyJointType.Continuous))
      throw TransmissionDesignError('Belt pulley "$pulley" needs a rotary joint "$jointId"');
    var member = pulley;
    var found = member == axis.child;
    for (_ in 0...definition.joints.length) {
      if (found) break;
      var parent:Null<String> = null;
      for (joint in definition.joints) {
        if (joint.child == member
          && joint.type == AssemblyJointType.Fixed) {
          parent = joint.parent;
        }
      }
      if (parent == null) break;
      member = parent;
      found = member == axis.child;
    }
    if (!found) throw TransmissionDesignError('Pulley "$pulley" does not turn with joint "$jointId"');
    final world = AssemblyFrames.transformVector(state.worldConnector(axis.parent, axis.parentConnector),
      axis.axis.x,
      axis.axis.y,
      axis.axis.z);
    final local = AssemblyFrames.transformVector(AssemblyFrames.inverse(state.worldPose(belt)),
      world.x, world.y, world.z);
    final centre = state.worldPose(pulley);
    final origin = state.worldConnector(axis.parent, axis.parentConnector);
    final offset = AssemblyFrames.transformVector(AssemblyFrames.inverse(state.worldPose(belt)),
      centre.x - origin.x,
      centre.y - origin.y,
      centre.z - origin.z);
    if (Math.abs(offset.x) > 1e-5 || Math.abs(offset.y)
      > 1e-5) {
      throw TransmissionDesignError('Pulley "$pulley" is eccentric to joint "$jointId"; align its shaft centre');
    }
    if (Math.abs(local.x) > 1e-5 || Math.abs(local.y) > 1e-5 || Math.abs(local.z)
      < 1e-5) {
      throw TransmissionDesignError('Pulley "$pulley" joint axis is not normal to its belt');
    }
    return local.z > 0 ? 1.0 : -1.0;
  }

  /** Certified weakest stiffness over the declared travel, from the same law used by physics. */
  public static function stiffness(belt:TimingBelt,
      path:BeltPath,
      leader:String,
      pulley:String,
      mechanical:AssemblyDefinition,
      ?context:BeltPoseContext):Float {
    final response = materia.assembly.PositionStiffness(law(belt, path, leader, pulley, mechanical, context));
    return response.range(id -> {
      for (joint in mechanical.joints) {
        if (joint.id == id) {
          final lower = joint.limits.lower, upper = joint.limits.upper;
          if (lower == null
            || upper == null) {
            throw TransmissionDesignError("Belt stiffness needs bounded physical travel");
          }
          final overtravel = joint.limits.overtravel ?? 0.0;
          return {lower: lower - overtravel, upper: upper + overtravel};
        }
      }
      throw TransmissionDesignError('Missing belt stiffness coordinate "$id"');
    }).minimum;
  }

  public static function posedBelt(belt:TimingBelt, path:BeltPath, state:AssemblyState):TimingBelt {
    final inverse = AssemblyFrames.inverse(state.worldPose(path.belt));
    final original = belt.wraps();
    if (path.wraps == null || path.wraps.length != original.length)
      throw TransmissionDesignError('Belt "${path.belt}" path has ${path.wraps?.length ?? 0} wrap attachments for ${original.length} wraps');
    final wraps:Array<BeltWrap> = [];
    for (index in 0...path.wraps.length) {
      final reference = path.wraps[index];
      final world = state.worldConnector(reference.instanceId, reference.connectorName);
      final point = AssemblyFrames.transformPoint(inverse, world.x, world.y, world.z);
      if (Math.abs(point.z)
        > 1e-5) {
        throw TransmissionDesignError("Belt wrap leaves its plane; align its pulley attachment");
      }
      wraps.push(BeltWrap(point.x, point.y, original[index].radius, original[index].side));
    }
    try return TimingBelt(belt.beltProfile,
      belt.width,
      wraps,
      null,
      belt.statedCordRigidity,
      belt.statedDampingRatio) catch (error:Exception)
      throw TransmissionDesignError('Belt "${path.belt}" wrap geometry is incompatible; update its pulley attachments: $error');
  }

  static function lengths(belt:TimingBelt,
      path:BeltPath, state:AssemblyState, anchor:Int, phase:Float):Array<Float> {
    final clamp = path.clamp;
    if (clamp == null) throw TransmissionDesignError("Carriage belt needs a clamp attachment");
    final world = state.worldConnector(clamp.instanceId, clamp.connectorName);
    final point = AssemblyFrames.transformPoint(AssemblyFrames.inverse(state.worldPose(path.belt)),
      world.x,
      world.y,
      world.z);
    if (Math.abs(point.z)
      > 1e-5) {
      throw TransmissionDesignError("Belt clamp leaves its plane; align its attachment with axis travel");
    }
    final difference = belt.clampDistanceAt(point.x, point.y) - belt.anchorDistance(anchor, phase);
    final a = difference - belt.length * Math.floor(difference / belt.length);
    final b = belt.length - a;
    if (!(a > 1e-6 && b
      > 1e-6)) {
      throw TransmissionDesignError('Belt "${path.belt}" clamp meets its drive anchor; give both elastic paths a free length');
    }
    return [a, b];
  }
}
