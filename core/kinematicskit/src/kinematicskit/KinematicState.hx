package kinematicskit;

import spatialkit.Transform3;
import std.units.Angle;
import std.units.Length;

/** DOF values (in `KinematicModel.dofJoint` order) plus optional root-pose overrides. */
class KinematicState {
  public final model:KinematicModel;
  public final q:Array<Float>;
  final rootPoses:Array<Null<Transform3>>;

  /** Starts every DOF at its driving joint's default value and every root at its model pose. */
  public function new(model:KinematicModel, ?q:Array<Float>) {
    if (model == null) throw "Kinematic state requires a model";
    this.model = model;
    if (q == null) {
      this.q = [for (dof in 0...model.dofCount()) model.jointDefault[model.dofJoint[dof]]];
    }
    else {
      if (q.length != model.dofCount()) throw 'Kinematic state requires ${model.dofCount()} values, got ${q.length}';
      this.q = q.copy();
    }
    rootPoses = [for (_ in 0...model.bodyCount()) null];
  }

  public function setRootPose(body:Int, pose:Transform3):Void {
    if (body < 0
      || body >= model.bodyCount() || model.bodyParentJoint[body] >= 0) {
      throw 'Kinematic body $body is not a root';
    }
    rootPoses[body] = Transform3.checked(pose, "Kinematic root pose");
  }

  /** The root's pose in this state: its override, or the model's pose. */
  public function rootPose(body:Int):Transform3 {
    var pose = rootPoses[body];
    return pose ?? model.bodyRootPoses[body];
  }

  public function copy():KinematicState {
    var result = new KinematicState(model, q);
    for (body in 0...rootPoses.length) result.rootPoses[body] = rootPoses[body];
    return result;
  }

  /** Sets a driving revolute joint's coordinate using a typed `Angle`. */
  public function setAngle(jointId:String, angle:Angle):Result<Void, String> {
    if (!angle.isFinite()) return Err('Angle for joint "$jointId" must be finite');
    final dof = try resolveTypedDof(jointId, JointKind.Revolute);
    q[dof] = angle.toRad();
    return Ok();
  }

  /** Sets a driving prismatic joint's travel using a typed `Length`. */
  public function setLength(jointId:String, travel:Length):Result<Void, String> {
    if (!travel.isFinite()) return Err('Length for joint "$jointId" must be finite');
    final dof = try resolveTypedDof(jointId, JointKind.Prismatic);
    q[dof] = travel.toM();
    return Ok();
  }

  /** Sets a driving joint's coordinate from a typed `JointValue`, verifying its physical dimension matches the joint. */
  public function setJointValue(jointId:String, value:JointValue):Result<Void, String> {
    return switch value {
      case Revolute(a): setAngle(jointId, a);
      case Prismatic(travel): setLength(jointId, travel);
    };
  }

  /** Reads a driving revolute joint's coordinate as a typed `Angle`. */
  public function angle(jointId:String):Result<Angle, String> {
    final dof = try resolveTypedDof(jointId, JointKind.Revolute);
    return Ok(Angle.rad(q[dof]));
  }

  /** Reads a driving prismatic joint's travel as a typed `Length`. */
  public function length(jointId:String):Result<Length, String> {
    final dof = try resolveTypedDof(jointId, JointKind.Prismatic);
    return Ok(Length.m(q[dof]));
  }

  /** Reads a driving joint's coordinate as a typed `JointValue`. */
  public function jointValue(jointId:String):Result<JointValue, String> {
    final dof = model.dofIndex(jointId);
    if (dof < 0) return Err('Joint "$jointId" does not drive a DOF of its own');
    return switch model.jointKind[model.dofJoint[dof]] {
      case JointKind.Revolute: Ok(JointValue.Revolute(Angle.rad(q[dof])));
      case JointKind.Prismatic: Ok(JointValue.Prismatic(Length.m(q[dof])));
      case JointKind.Fixed: Err('Joint "$jointId" is fixed');
    };
  }

  function resolveTypedDof(jointId:String, expectedKind:JointKind):Result<Int, String> {
    final dof = model.dofIndex(jointId);
    if (dof < 0) return Err('Joint "$jointId" does not drive a DOF of its own');
    final actualKind = model.jointKind[model.dofJoint[dof]];
    if (actualKind != expectedKind) {
      final expectedLabel = expectedKind == JointKind.Revolute ? "revolute" : "prismatic";
      return Err('Joint "$jointId" is not $expectedLabel');
    }
    return Ok(dof);
  }
}
