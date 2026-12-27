package kinematicskit;

import spatialkit.Transform3;
import std.units.Angle;
import std.units.Length;

/**
 * An immutable compiled kinematic forest. Bodies are joined by tree joints;
 * coupled joints share their source's degree of freedom (DOF); frames are
 * fixed offsets on bodies; closures are extra equality constraints that
 * forward kinematics never walks. Build one with `KinematicModelBuilder`.
 *
 * Transforms are stored flat, seven floats each (x, y, z, qx, qy, qz, qw).
 * The arrays are shared with snapshots and solvers and must not be modified.
 */
class KinematicModel {
  /** `jointSource` of a joint that sums several DOF terms. */
  public static inline final COMBINED = -2;

  public final bodyIds:Array<String>;
  /** Incoming tree joint per body, or -1 for a root. */
  public final bodyParentJoint:Array<Int>;
  public final bodyRootPoses:Array<Transform3>;
  /** Bodies with every parent before its children. */
  public final bodyOrder:Array<Int>;
  /** Movable joints from each body's root to the body, root first. */
  public final bodyChain:Array<Array<Int>>;
  /** The root body each body hangs from (itself for a root). */
  public final bodyRoot:Array<Int>;

  public final jointIds:Array<String>;
  public final jointKind:Array<JointKind>;
  public final jointParent:Array<Int>;
  public final jointChild:Array<Int>;
  public final jointParentTJoint:Array<Float>;
  public final jointJointTChild:Array<Float>;
  /** Unit motion axis per joint in the joint frame, three floats each. */
  public final jointAxis:Array<Float>;
  /** Joints with every parent joint before its children. */
  public final jointOrder:Array<Int>;
  /** Joints with every coupling source before its targets. */
  public final jointValueOrder:Array<Int>;
  /** The DOF that drives each movable joint (directly or through couplings); -1 when fixed. */
  public final jointDof:Array<Int>;
  /**
   * Coupling source joint, or -1 when the joint is fixed or drives its own DOF, or `COMBINED` when it
   * sums several couplings' terms (a CoreXY motor). Then `jointDof` and `jointScale` hold only its
   * first term: use the terms below.
   */
  public final jointSource:Array<Int>;
  public final jointRatio:Array<Float>;
  public final jointOffset:Array<Float>;
  /** d(joint value) / d(DOF value): 1 for a driving joint, the ratio product for a coupled one. */
  public final jointScale:Array<Float>;
  /**
   * Every movable joint's value as an affine map of the DOF values: the terms (DOF and scale) of joint
   * `j` are `jointTermStart[j]` up to `jointTermStart[j + 1]`, plus `jointConstant[j]`. A driving joint
   * has one term of scale 1; a fixed joint none.
   */
  public final jointTermStart:Array<Int>;
  public final jointTermDof:Array<Int>;
  public final jointTermScale:Array<Float>;
  public final jointConstant:Array<Float>;
  public final jointLower:Array<Float>;
  public final jointUpper:Array<Float>;
  public final jointDefault:Array<Float>;

  /** The driving joint of each DOF, in authored joint order. */
  public final dofJoint:Array<Int>;
  /** DOF ranges after intersecting coupled joints' limits; infinite when unbounded. */
  public final dofLower:Array<Float>;
  public final dofUpper:Array<Float>;

  public final frameIds:Array<String>;
  public final frameBody:Array<Int>;
  public final frameOffset:Array<Float>;

  public final closureIds:Array<String>;
  public final closureKind:Array<ClosureKind>;
  public final closureFrameA:Array<Int>;
  public final closureFrameB:Array<Int>;
  public final closureAxis:Array<Float>;
  public final closureTolerance:Array<Null<Float>>;
  public final closureValue:Array<Float>;
  public final closureAxisSign:Array<Float>;

  final bodyIndexById = Map<String, Int>();
  final jointIndexById = Map<String, Int>();
  final frameIndexById = Map<String, Int>();
  final closureIndexById = Map<String, Int>();

  @:allow(kinematicskit.KinematicModelBuilder) function new(parts:KinematicModelParts) {
    this.bodyIds = parts.bodyIds;
    this.bodyParentJoint = parts.bodyParentJoint;
    this.bodyRootPoses = parts.bodyRootPoses;
    this.bodyRoot = parts.bodyRoot;
    this.bodyOrder = parts.bodyOrder;
    this.bodyChain = parts.bodyChain;
    this.jointIds = parts.jointIds;
    this.jointKind = parts.jointKind;
    this.jointParent = parts.jointParent;
    this.jointChild = parts.jointChild;
    this.jointParentTJoint = parts.jointParentTJoint;
    this.jointJointTChild = parts.jointJointTChild;
    this.jointAxis = parts.jointAxis;
    this.jointOrder = parts.jointOrder;
    this.jointValueOrder = parts.jointValueOrder;
    this.jointDof = parts.jointDof;
    this.jointSource = parts.jointSource;
    this.jointRatio = parts.jointRatio;
    this.jointOffset = parts.jointOffset;
    this.jointTermStart = parts.jointTermStart;
    this.jointTermDof = parts.jointTermDof;
    this.jointTermScale = parts.jointTermScale;
    this.jointConstant = parts.jointConstant;
    this.jointScale = parts.jointScale;
    this.jointLower = parts.jointLower;
    this.jointUpper = parts.jointUpper;
    this.jointDefault = parts.jointDefault;
    this.dofJoint = parts.dofJoint;
    this.dofLower = parts.dofLower;
    this.dofUpper = parts.dofUpper;
    this.frameIds = parts.frameIds;
    this.frameBody = parts.frameBody;
    this.frameOffset = parts.frameOffset;
    this.closureIds = parts.closureIds;
    this.closureKind = parts.closureKind;
    this.closureFrameA = parts.closureFrameA;
    this.closureFrameB = parts.closureFrameB;
    this.closureAxis = parts.closureAxis;
    this.closureTolerance = parts.closureTolerance;
    this.closureValue = parts.closureValue;
    this.closureAxisSign = parts.closureAxisSign;
    for (i in 0...bodyIds.length) bodyIndexById.set(bodyIds[i], i);
    for (i in 0...jointIds.length) jointIndexById.set(jointIds[i], i);
    for (i in 0...frameIds.length) frameIndexById.set(frameIds[i], i);
    for (i in 0...closureIds.length) closureIndexById.set(closureIds[i], i);
  }

  public function bodyCount():Int return bodyIds.length;
  public function jointCount():Int return jointIds.length;
  public function dofCount():Int return dofJoint.length;
  public function frameCount():Int return frameIds.length;
  public function closureCount():Int return closureIds.length;

  /** Compiled index of a body, joint, frame or closure ID; -1 when absent. */
  public function bodyIndex(id:String):Int return indexIn(bodyIndexById, id);
  public function jointIndex(id:String):Int return indexIn(jointIndexById, id);
  public function frameIndex(id:String):Int return indexIn(frameIndexById, id);
  public function closureIndex(id:String):Int return indexIn(closureIndexById, id);

  /** The DOF a joint ID drives directly; -1 when the joint is fixed, coupled, or absent. */
  public function dofIndex(jointId:String):Int {
    final joint = jointIndex(jointId);
    return joint >= 0 && jointSource[joint] == -1 ? jointDof[joint] : -1;
  }

  public function dofId(dof:Int):String return jointIds[dofJoint[dof]];

  /** True when the DOF is revolute (its value is an angle). */
  public function dofIsAngular(dof:Int):Bool return jointKind[dofJoint[dof]] == JointKind.Revolute;

  /** True when the DOF is prismatic (its value is a linear travel length). */
  public function dofIsLinear(dof:Int):Bool return jointKind[dofJoint[dof]] == JointKind.Prismatic;

  /** Lower angular limit of revolute joint `joint` (`Ok(null)` when unbounded). */
  public function jointLowerAngle(joint:Int):Result<Null<Angle>, String> {
    if (joint < 0 || joint >= jointIds.length) return Err('Kinematic joint index $joint is out of range');
    if (jointKind[joint] != JointKind.Revolute)
      return Err('Kinematic joint "${jointIds[joint]}" is not revolute');
    final lo = jointLower[joint];
    return Ok(Math.isFinite(lo) ? Angle.rad(lo) : null);
  }

  /** Upper angular limit of revolute joint `joint` (`Ok(null)` when unbounded). */
  public function jointUpperAngle(joint:Int):Result<Null<Angle>, String> {
    if (joint < 0 || joint >= jointIds.length) return Err('Kinematic joint index $joint is out of range');
    if (jointKind[joint] != JointKind.Revolute)
      return Err('Kinematic joint "${jointIds[joint]}" is not revolute');
    final hi = jointUpper[joint];
    return Ok(Math.isFinite(hi) ? Angle.rad(hi) : null);
  }

  /** Lower linear travel limit of prismatic joint `joint` (`Ok(null)` when unbounded). */
  public function jointLowerLength(joint:Int):Result<Null<Length>, String> {
    if (joint < 0 || joint >= jointIds.length) return Err('Kinematic joint index $joint is out of range');
    if (jointKind[joint] != JointKind.Prismatic)
      return Err('Kinematic joint "${jointIds[joint]}" is not prismatic');
    final lo = jointLower[joint];
    return Ok(Math.isFinite(lo) ? Length.m(lo) : null);
  }

  /** Upper linear travel limit of prismatic joint `joint` (`Ok(null)` when unbounded). */
  public function jointUpperLength(joint:Int):Result<Null<Length>, String> {
    if (joint < 0 || joint >= jointIds.length) return Err('Kinematic joint index $joint is out of range');
    if (jointKind[joint] != JointKind.Prismatic)
      return Err('Kinematic joint "${jointIds[joint]}" is not prismatic');
    final hi = jointUpper[joint];
    return Ok(Math.isFinite(hi) ? Length.m(hi) : null);
  }

  /** Default coordinate of movable joint `joint` as a typed `JointValue`. */
  public function jointDefaultValue(joint:Int):Result<JointValue, String> {
    if (joint < 0 || joint >= jointIds.length) return Err('Kinematic joint index $joint is out of range');
    return switch jointKind[joint] {
      case JointKind.Revolute: Ok(JointValue.Revolute(Angle.rad(jointDefault[joint])));
      case JointKind.Prismatic: Ok(JointValue.Prismatic(Length.m(jointDefault[joint])));
      case JointKind.Fixed: Err('Kinematic joint "${jointIds[joint]}" is fixed');
    };
  }

  /** Effective lower angular limit of revolute DOF `dof` after couplings (`Ok(null)` when unbounded). */
  public function dofLowerAngle(dof:Int):Result<Null<Angle>, String> {
    if (dof < 0 || dof >= dofJoint.length) return Err('Kinematic DOF index $dof is out of range');
    if (!dofIsAngular(dof)) return Err('Kinematic DOF "${dofId(dof)}" is not revolute');
    final lo = dofLower[dof];
    return Ok(Math.isFinite(lo) ? Angle.rad(lo) : null);
  }

  /** Effective upper angular limit of revolute DOF `dof` after couplings (`Ok(null)` when unbounded). */
  public function dofUpperAngle(dof:Int):Result<Null<Angle>, String> {
    if (dof < 0 || dof >= dofJoint.length) return Err('Kinematic DOF index $dof is out of range');
    if (!dofIsAngular(dof)) return Err('Kinematic DOF "${dofId(dof)}" is not revolute');
    final hi = dofUpper[dof];
    return Ok(Math.isFinite(hi) ? Angle.rad(hi) : null);
  }

  /** Effective lower linear limit of prismatic DOF `dof` after couplings (`Ok(null)` when unbounded). */
  public function dofLowerLength(dof:Int):Result<Null<Length>, String> {
    if (dof < 0 || dof >= dofJoint.length) return Err('Kinematic DOF index $dof is out of range');
    if (!dofIsLinear(dof)) return Err('Kinematic DOF "${dofId(dof)}" is not prismatic');
    final lo = dofLower[dof];
    return Ok(Math.isFinite(lo) ? Length.m(lo) : null);
  }

  /** Effective upper linear limit of prismatic DOF `dof` after couplings (`Ok(null)` when unbounded). */
  public function dofUpperLength(dof:Int):Result<Null<Length>, String> {
    if (dof < 0 || dof >= dofJoint.length) return Err('Kinematic DOF index $dof is out of range');
    if (!dofIsLinear(dof)) return Err('Kinematic DOF "${dofId(dof)}" is not prismatic');
    final hi = dofUpper[dof];
    return Ok(Math.isFinite(hi) ? Length.m(hi) : null);
  }

  public function frameTransform(frame:Int):Transform3 return Transform3.readFlat(frameOffset, frame * 7);

  static function indexIn(map:Map<String, Int>, id:String):Int {
    if (id == null) return -1;
    final index = map.get(id);
    return index ?? -1;
  }
}
