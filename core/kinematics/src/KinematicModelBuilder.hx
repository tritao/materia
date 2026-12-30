package materia.kinematics;

import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.units.Angle;
import std.units.Length;

/** Optional axis, limits, default coordinate, and wrap flag for `KinematicModelBuilder.addJoint`. */
typedef JointOptions = {
  ?axis:Vec3,
  ?lower:Float,
  ?upper:Float,
  ?defaultValue:Float,
  ?continuous:Bool
}

/** Optional typed angle limits, default coordinate, and wrap flag for `KinematicModelBuilder.addRevoluteJoint`. */
typedef RevoluteJointLimits = {
  ?lower:Angle,
  ?upper:Angle,
  ?defaultValue:Angle,
  ?continuous:Bool
}

/** Optional typed length limits and default travel for `KinematicModelBuilder.addPrismaticJoint`. */
typedef PrismaticJointLimits = {
  ?lower:Length,
  ?upper:Length,
  ?defaultValue:Length
}

/**
 * Collects bodies, joints, couplings, frames and closures, then compiles
 * them into an immutable `KinematicModel`. Indices returned by the `add*`
 * methods are the compiled indices.
 */
class KinematicModelBuilder {
  final bodyIds:Array<String> = [];
  final bodyRootPoses:Array<Null<Transform3>> = [];
  final joints:Array<JointSpec> = [];
  final couplings:Array<CouplingSpec> = [];
  final frames:Array<FrameSpec> = [];
  final closures:Array<ClosureSpec> = [];
  final bodyIndexById = Map<String, Int>();
  final jointIndexById = Map<String, Int>();
  final frameIndexById = Map<String, Int>();
  final closureIndexById = Map<String, Int>();

  public function new() {}

  public function addBody(id:String):Int {
    requireId(id, "Kinematic body");
    if (bodyIndexById.exists(id)) throw 'Kinematic body "$id" is declared more than once';
    bodyIndexById.set(id, bodyIds.length);
    bodyIds.push(id);
    bodyRootPoses.push(null);
    return bodyIds.length - 1;
  }

  /** The pose a root body takes when the state does not override it (identity by default). */
  public function setRootPose(body:Int, pose:Transform3):Void {
    requireBody(body);
    bodyRootPoses[body] = Transform3.checked(pose, 'Root pose of body "${bodyIds[body]}"');
  }

  /**
   * A tree joint: `child = parent · parentTJoint · motion(axis, value) · jointTChild`.
   * `axis` is expressed in the joint frame and normalized here. Limits default
   * to unbounded; `continuous` marks a revolute joint whose value may wrap.
   */
  public function addJoint(id:String,
      kind:JointKind,
      parent:Int,
      child:Int,
      parentTJoint:Transform3,
      jointTChild:Transform3,
      ?options:JointOptions):Int {
    final axis = options?.axis;
    final lower = options?.lower;
    final upper = options?.upper;
    final defaultValue = options?.defaultValue ?? 0.0;
    final continuous = options?.continuous ?? false;
    requireId(id, "Kinematic joint");
    if (jointIndexById.exists(id)) throw 'Kinematic joint "$id" is declared more than once';
    requireBody(parent);
    requireBody(child);
    if (parent == child) throw 'Kinematic joint "$id" connects body "${bodyIds[child]}" to itself';
    var ax = 0.0;
    var ay = 0.0;
    var az = 1.0;
    if (kind != JointKind.Fixed) {
      if (axis == null) throw 'Kinematic joint "$id" needs a motion axis';
      final norm = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
      if (!Math.isFinite(norm) || norm < 1e-9) throw 'Kinematic joint "$id" has a zero or non-finite axis';
      ax = axis.x;
      ay = axis.y;
      az = axis.z;
      if (norm != 1.0) {
        ax /= norm;
        ay /= norm;
        az /= norm;
      }
    }
    final lo = lower ?? Math.NEGATIVE_INFINITY;
    final hi = upper ?? Math.POSITIVE_INFINITY;
    if (Math.isNaN(lo) || Math.isNaN(hi) || lo > hi) throw 'Kinematic joint "$id" has invalid limits';
    if (!Math.isFinite(defaultValue)) throw 'Kinematic joint "$id" default value must be finite';
    jointIndexById.set(id, joints.length);
    joints.push({
      id: id,
      kind: kind,
      parent: parent,
      child: child,
      parentTJoint: Transform3.checked(parentTJoint, 'Kinematic joint "$id" parent frame'),
      jointTChild: Transform3.checked(jointTChild, 'Kinematic joint "$id" child frame'),
      ax: ax,
      ay: ay,
      az: az,
      lower: lo,
      upper: hi,
      defaultValue: defaultValue,
      continuous: continuous && kind == JointKind.Revolute
    });
    return joints.length - 1;
  }

  /** Typed builder for a revolute joint with `Angle` limits and default coordinate. */
  public function addRevoluteJoint(id:String,
      parent:Int,
      child:Int,
      parentTJoint:Transform3,
      jointTChild:Transform3,
      axis:Vec3,
      ?limits:RevoluteJointLimits):Int {
    return addJoint(id,
      JointKind.Revolute,
      parent,
      child,
      parentTJoint,
      jointTChild,
      {
        axis: axis,
        lower: limits?.lower?.toRad(),
        upper: limits?.upper?.toRad(),
        defaultValue: limits?.defaultValue?.toRad() ?? 0.0,
        continuous: limits?.continuous ?? false
      });
  }

  /** Typed builder for a prismatic joint with `Length` limits and default travel. */
  public function addPrismaticJoint(id:String,
      parent:Int,
      child:Int,
      parentTJoint:Transform3,
      jointTChild:Transform3,
      axis:Vec3,
      ?limits:PrismaticJointLimits):Int {
    return addJoint(id,
      JointKind.Prismatic,
      parent,
      child,
      parentTJoint,
      jointTChild,
      {
        axis: axis,
        lower: limits?.lower?.toM(),
        upper: limits?.upper?.toM(),
        defaultValue: limits?.defaultValue?.toM() ?? 0.0,
        continuous: false
      });
  }

  /** Typed builder for a fixed weld joint between `parent` and `child`. */
  public function addFixedJoint(id:String,
      parent:Int,
      child:Int,
      parentTJoint:Transform3,
      jointTChild:Transform3):Int {
    return addJoint(id, JointKind.Fixed, parent, child, parentTJoint, jointTChild);
  }

  /**
   * Drives `target`'s value as `ratio * value(source) + offset`; the target gets no DOF of its own.
   * Coupling a target to several sources sums their terms: `Σ ratioᵢ * value(sourceᵢ) + Σ offsetᵢ`.
   */
  public function couple(target:String, source:String, ratio:Float, offset:Float):Void {
    if (!Math.isFinite(ratio) || ratio == 0.0 || !Math.isFinite(offset))
      throw 'Kinematic coupling of "$target" needs a finite non-zero ratio and finite offset';
    couplings.push(CouplingSpec(target, source, ratio, offset));
  }

  public function addFrame(id:String, body:Int, bodyTFrame:Transform3):Int {
    requireId(id, "Kinematic frame");
    if (frameIndexById.exists(id)) throw 'Kinematic frame "$id" is declared more than once';
    requireBody(body);
    frameIndexById.set(id, frames.length);
    frames.push(FrameSpec(id, body, Transform3.checked(bodyTFrame, 'Kinematic frame "$id"')));
    return frames.length - 1;
  }

  /** Index of a frame added so far; -1 when absent. */
  public function frameIndex(id:String):Int {
    final index = frameIndexById.get(id);
    return index ?? -1;
  }

  /**
   * A loop closure between two frames. Closures are never tree edges: forward
   * kinematics ignores them, and solvers treat them as equality tasks. `axis`
   * is expressed in both frames (Revolute/Prismatic); `tolerance` is the
   * authored position tolerance, if any; `value` is the planar offset,
   * distance or angle the kind needs.
   */
  public function addClosure(id:String,
      kind:ClosureKind,
      frameA:Int,
      frameB:Int,
      ?axis:Vec3,
      ?tolerance:Float,
      value:Float = 0):Int {
    requireId(id, "Kinematic closure");
    if (closureIndexById.exists(id)) throw 'Kinematic closure "$id" is declared more than once';
    if (frameA < 0 || frameA >= frames.length
      || frameB < 0 || frameB >= frames.length) {
      throw 'Kinematic closure "$id" references an unknown frame';
    }
    var ax = 0.0;
    var ay = 0.0;
    var az = 1.0;
    if (axis != null) {
      final norm = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
      if (!Math.isFinite(norm) || norm < 1e-9) throw 'Kinematic closure "$id" has a zero or non-finite axis';
      ax = axis.x / norm;
      ay = axis.y / norm;
      az = axis.z / norm;
    } else if (kind != ClosureKind.Fixed
      && kind != ClosureKind.Spherical && kind != ClosureKind.Distance) {
      throw 'Kinematic closure "$id" needs an axis';
    }
    if (!Math.isFinite(value)) throw 'Kinematic closure "$id" value must be finite';
    if (tolerance != null && (!Math.isFinite(tolerance)
      || tolerance <= 0.0)) {
      throw 'Kinematic closure "$id" tolerance must be finite and positive';
    }
    closureIndexById.set(id, closures.length);
    closures.push({
      id: id,
      kind: kind,
      frameA: frameA,
      frameB: frameB,
      ax: ax,
      ay: ay,
      az: az,
      tolerance: tolerance,
      value: value,
      axisSign: 0.0
    });
    return closures.length - 1;
  }

  /**
   * Optional oriented axis alignment for `Planar`, `Parallel`, or `Cylindrical` closures:
   * `+1` requires matching axis direction (`a·b = +1`), `-1` requires opposing (`a·b = -1`),
   * and `0` (default) accepts either parallel or anti-parallel axes.
   */
  public function setClosureAxisSign(closure:Int, sign:Float):Void {
    if (closure < 0 || closure >= closures.length) throw 'Kinematic closure index $closure is out of range';
    final normalized = if (sign > 0.0) 1.0 else if (sign < 0.0) -1.0 else 0.0;
    final c = closures[closure];
    closures[closure] = {
      id: c.id,
      kind: c.kind,
      frameA: c.frameA,
      frameB: c.frameB,
      ax: c.ax,
      ay: c.ay,
      az: c.az,
      tolerance: c.tolerance,
      value: c.value,
      axisSign: normalized
    };
  }

  /** Typed builder for a `ClosureKind.Distance` closure with `Length` target and optional tolerance. */
  public function addDistanceClosure(id:String,
      frameA:Int,
      frameB:Int,
      distance:Length,
      ?tolerance:Length):Int {
    return addClosure(id,
      ClosureKind.Distance,
      frameA,
      frameB,
      null,
      tolerance?.toM(),
      distance.toM());
  }

  /** Typed builder for a `ClosureKind.Angle` closure with `Angle` target and optional tolerance. */
  public function addAngleClosure(id:String,
      frameA:Int,
      frameB:Int,
      axis:Vec3,
      angle:Angle,
      ?tolerance:Length):Int {
    return addClosure(id,
      ClosureKind.Angle,
      frameA,
      frameB,
      axis,
      tolerance?.toM(),
      angle.toRad());
  }

  public function build():KinematicModel {
    final bodyCount = bodyIds.length;
    final jointCount = joints.length;

    // Tree structure: at most one incoming joint per body, no cycles.
    final parentJoint = [for (_ in 0...bodyCount) -1];
    for (index in 0...jointCount) {
      final joint = joints[index];
      if (parentJoint[joint.child] >= 0) {
        throw 'Kinematic body "${bodyIds[joint.child]}" has two parent joints '
          + '("${joints[parentJoint[joint.child]].id}" and "${joint.id}"); make one of them a closure';
      }
      parentJoint[joint.child] = index;
    }
    final jointOrder:Array<Int> = [];
    final bodyOrder:Array<Int> = [];
    final children:Array<Array<Int>> = [for (_ in 0...bodyCount) []];
    for (index in 0...jointCount) children[joints[index].parent].push(index);
    for (body in 0...bodyCount) {
      if (parentJoint[body] < 0) {
        final stack = [body];
        while (stack.length > 0) {
          final current = stack.shift();
          if (current == null) continue;
          bodyOrder.push(current);
          for (joint in children[current]) {
            jointOrder.push(joint);
            stack.push(joints[joint].child);
          }
        }
      }
    }
    if (bodyOrder.length != bodyCount) {
      for (body in 0...bodyCount) {
        if (!bodyOrder.contains(body)) throw 'Kinematic tree contains a cycle through body "${bodyIds[body]}"';
      }
    }

    // Couplings: a coupled joint is the sum of its couplings' terms. Resolve each to the DOFs that
    // ultimately drive it.
    final couplingsOf = Map<Int, Array<CouplingSpec>>();
    for (coupling in couplings) {
      final target = jointIndexById.get(coupling.target);
      final source = jointIndexById.get(coupling.source);
      if (target == null || source
        == null) {
        throw 'Kinematic coupling "${coupling.target}" <- "${coupling.source}" references an unknown joint';
      }
      if (target == source) throw 'Kinematic joint "${coupling.target}" cannot drive itself';
      if (joints[target].kind == JointKind.Fixed || joints[source].kind == JointKind.Fixed)
        throw 'Kinematic coupling "${coupling.target}" <- "${coupling.source}" needs two movable joints';
      var terms = couplingsOf.get(target);
      if (terms == null) {
        terms = [];
        couplingsOf.set(target, terms);
      }
      for (term in terms) {
        if (term.source
          == coupling.source) {
          throw 'Kinematic joint "${coupling.target}" is coupled to "${coupling.source}" twice';
        }
      }
      terms.push(coupling);
    }

    final jointDof = [for (_ in 0...jointCount) -1];
    final jointSource = [for (_ in 0...jointCount) -1];
    final jointRatio = [for (_ in 0...jointCount) 1.0];
    final jointOffset = [for (_ in 0...jointCount) 0.0];
    final jointScale = [for (_ in 0...jointCount) 0.0];
    final dofJoint:Array<Int> = [];
    for (index in 0...jointCount) {
      if (joints[index].kind == JointKind.Fixed || couplingsOf.exists(index)) continue;
      jointDof[index] = dofJoint.length;
      jointScale[index] = 1.0;
      dofJoint.push(index);
    }
    // Values are computed in `valueOrder`: every source before its targets.
    final valueOrder:Array<Int> = [];
    final resolved = [for (_ in 0...jointCount) false];
    for (index in 0...jointCount) {
      if (jointDof[index] >= 0 || joints[index].kind == JointKind.Fixed) {
        resolved[index] = true;
        valueOrder.push(index);
      }
    }
    // Each joint as an affine map of the DOF values: its terms (a DOF and its scale) and constant.
    final termDofs:Array<Array<Int>> = [for (index in 0...jointCount) jointDof[index] >= 0 ? [jointDof[index]] : []];
    final termScales:Array<Array<Float>> = [for (index in 0...jointCount) jointDof[index] >= 0 ? [1.0] : []];
    final constants = [for (_ in 0...jointCount) 0.0];
    final visiting = [for (_ in 0...jointCount) false];
    for (index in 0...jointCount) {
      if (!resolved[index]) {
        // Depth first: a joint resolves after every source it sums.
        final stack = [index];
        final next = [0];
        visiting[index] = true;
        while (stack.length > 0) {
          final current = stack[stack.length - 1];
          final terms = couplingsOf.get(current);
          if (terms == null) throw 'Kinematic joint "${joints[current].id}" has no coupling';
          final cursor = next[next.length - 1];
          if (cursor < terms.length) {
            next[next.length - 1] = cursor + 1;
            final source = sourceIndex(terms[cursor]);
            if (resolved[source]) continue;
            if (visiting[source]) throw 'Kinematic couplings form a cycle through joint "${joints[source].id}"';
            visiting[source] = true;
            stack.push(source);
            next.push(0);
            continue;
          }
          final dofs:Array<Int> = [];
          final scales:Array<Float> = [];
          var constant = 0.0;
          for (term in terms) {
            final source = sourceIndex(term);
            for (k in 0...termDofs[source].length) {
              final at = dofs.indexOf(termDofs[source][k]);
              if (at < 0) {
                dofs.push(termDofs[source][k]);
                scales.push(termScales[source][k] * term.ratio);
              } else {
                scales[at] += termScales[source][k] * term.ratio;
              }
            }
            constant += constants[source] * term.ratio + term.offset;
          }
          termDofs[current] = dofs;
          termScales[current] = scales;
          constants[current] = constant;
          // One term from a single-DOF joint keeps the chained form (source, ratio, offset).
          if (terms.length == 1 && termDofs[sourceIndex(terms[0])].length == 1
            && jointSource[sourceIndex(terms[0])] != KinematicModel.COMBINED) {
            jointSource[current] = sourceIndex(terms[0]);
            jointRatio[current] = terms[0].ratio;
            jointOffset[current] = terms[0].offset;
            jointDof[current] = dofs[0];
            jointScale[current] = scales[0];
          } else {
            jointSource[current] = KinematicModel.COMBINED;
            jointDof[current] = dofs.length > 0 ? dofs[0] : -1;
            jointScale[current] = dofs.length > 0 ? scales[0] : 0.0;
          }
          resolved[current] = true;
          visiting[current] = false;
          valueOrder.push(current);
          stack.pop();
          next.pop();
        }
      }
    }

    // DOF ranges: each driving joint's own limits, narrowed by every singly-driven coupled joint's
    // limits. A combined joint's limits bound a sum of DOFs, not a box, so they are not folded in.
    final dofCount = dofJoint.length;
    final dofLower = [for (dof in 0...dofCount) joints[dofJoint[dof]].lower];
    final dofUpper = [for (dof in 0...dofCount) joints[dofJoint[dof]].upper];
    for (index in 0...jointCount) {
      if (jointSource[index] >= 0) {
        final dof = jointDof[index];
        final a = termScales[index][0];
        final b = constants[index];
        var lo = (joints[index].lower - b) / a;
        var hi = (joints[index].upper - b) / a;
        if (a < 0.0) {
          final swap = lo;
          lo = hi;
          hi = swap;
        }
        if (!Math.isNaN(lo) && lo > dofLower[dof]) dofLower[dof] = lo;
        if (!Math.isNaN(hi) && hi < dofUpper[dof]) dofUpper[dof] = hi;
        if (dofLower[dof]
          > dofUpper[dof]) {
          throw 'Coupled joint "${joints[index].id}" leaves joint "${joints[dofJoint[dof]].id}" no valid range';
        }
      }
    }

    // Movable joints on the path from each body's root, for Jacobians.
    final bodyChain:Array<Array<Int>> = [for (_ in 0...bodyCount) []];
    for (body in bodyOrder) {
      final joint = parentJoint[body];
      if (joint < 0) continue;
      final chain = bodyChain[joints[joint].parent].copy();
      if (joints[joint].kind != JointKind.Fixed) chain.push(joint);
      bodyChain[body] = chain;
    }

    final bodyRoot = [for (body in 0...bodyCount) body];
    for (body in bodyOrder) {
      final joint = parentJoint[body];
      if (joint >= 0) bodyRoot[body] = bodyRoot[joints[joint].parent];
    }

    final rootPoses:Array<Transform3> = [];
    for (body in 0...bodyCount) {
      final pose = bodyRootPoses[body];
      rootPoses.push(pose ?? Transform3.identity());
    }

    final parts = KinematicModelParts {
      bodyIds = bodyIds.copy(),
      bodyParentJoint = parentJoint,
      bodyRootPoses = rootPoses,
      bodyOrder,
      bodyChain,
      bodyRoot,
      jointIds = [for (joint in joints) joint.id],
      jointKind = [for (joint in joints) joint.kind],
      jointParent = [for (joint in joints) joint.parent],
      jointChild = [for (joint in joints) joint.child],
      jointParentTJoint = flatten([for (joint in joints) joint.parentTJoint]),
      jointJointTChild = flatten([for (joint in joints) joint.jointTChild]),
      jointAxis = axes(),
      jointOrder,
      jointValueOrder = valueOrder,
      jointDof,
      jointSource,
      jointRatio,
      jointOffset,
      jointScale
    };
    final termStart = [0];
    final termDof:Array<Int> = [];
    final termScale:Array<Float> = [];
    for (index in 0...jointCount) {
      for (k in 0...termDofs[index].length) {
        termDof.push(termDofs[index][k]);
        termScale.push(termScales[index][k]);
      }
      termStart.push(termDof.length);
    }
    parts.jointTermStart = termStart;
    parts.jointTermDof = termDof;
    parts.jointTermScale = termScale;
    parts.jointConstant = constants;
    parts.jointLower = [for (joint in joints) joint.lower];
    parts.jointUpper = [for (joint in joints) joint.upper];
    parts.jointDefault = [for (joint in joints) joint.defaultValue];
    parts.dofJoint = dofJoint;
    parts.dofLower = dofLower;
    parts.dofUpper = dofUpper;
    parts.frameIds = [for (frame in frames) frame.id];
    parts.frameBody = [for (frame in frames) frame.body];
    parts.frameOffset = flatten([for (frame in frames) frame.bodyTFrame]);
    parts.closureIds = [for (closure in closures) closure.id];
    parts.closureKind = [for (closure in closures) closure.kind];
    parts.closureFrameA = [for (closure in closures) closure.frameA];
    parts.closureFrameB = [for (closure in closures) closure.frameB];
    parts.closureAxis = closureAxes();
    parts.closureTolerance = [for (closure in closures) closure.tolerance];
    parts.closureValue = [for (closure in closures) closure.value];
    parts.closureAxisSign = [for (closure in closures) closure.axisSign];
    return KinematicModel(parts);
  }

  function axes():Array<Float> {
    final result:Array<Float> = [];
    for (joint in joints) {
      result.push(joint.ax);
      result.push(joint.ay);
      result.push(joint.az);
    }
    return result;
  }

  function closureAxes():Array<Float> {
    final result:Array<Float> = [];
    for (closure in closures) {
      result.push(closure.ax);
      result.push(closure.ay);
      result.push(closure.az);
    }
    return result;
  }

  function sourceIndex(coupling:CouplingSpec):Int {
    final index = jointIndexById.get(coupling.source);
    if (index == null) throw 'Kinematic coupling source "${coupling.source}" is not a joint';
    return index;
  }

  static function flatten(values:Array<Transform3>):Array<Float> {
    final result:Array<Float> = [];
    for (value in values) value.writeTo(result);
    return result;
  }

  function requireBody(body:Int):Void {
    if (body < 0 || body >= bodyIds.length) throw 'Kinematic body index $body is not part of the model';
  }

  static function requireId(id:String, what:String):Void {
    if (id == null || id == "") throw '$what needs a non-empty ID';
  }
}

private typedef JointSpec = {
  id:String,
  kind:JointKind,
  parent:Int,
  child:Int,
  parentTJoint:Transform3,
  jointTChild:Transform3,
  ax:Float,
  ay:Float,
  az:Float,
  lower:Float,
  upper:Float,
  defaultValue:Float,
  continuous:Bool
}

private class CouplingSpec {

  public function new(public final target:String, public final source:String, public final ratio:Float,
      public final offset:Float) {}
}

private class FrameSpec {

  public function new(public final id:String, public final body:Int, public final bodyTFrame:Transform3) {}
}

private typedef ClosureSpec = {
  id:String,
  kind:ClosureKind,
  frameA:Int,
  frameB:Int,
  ax:Float,
  ay:Float,
  az:Float,
  tolerance:Null<Float>,
  value:Float,
  axisSign:Float
}
