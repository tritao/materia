package materia.machine.process.pressbrake;

import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Nominal rigid ram-group facts. Contact/constraint uncertainty needs a separate bound before admission. */
class PressRamBraking {
  public final movingMassKg:Float;
  public final neutralForceN:Float;
  public final returnSpeedMmPerSecond:Float;
  final members:Array<String>;

  function new(mass:Float, force:Float, speed:Float, members:Array<String>) {
    movingMassKg = mass;
    neutralForceN = force;
    returnSpeedMmPerSecond = speed;
    this.members = members.copy();
  }

  public function joints():ReadonlyArray<String> return members;

  /** Only parallel root-mounted sliders, rigid unit couplings and a shared closed-centre valve are supported. */
  public static function of(model:RobotModel, ram:String):PressRamBraking {
    if (model.floatingBase) throw "Ram braking needs a fixed base";
    var primary:Null<Joint> = null;
    for (joint in model.joints) {
      if (joint.id == ram) primary = joint;
    }
    if (primary == null) throw "Ram braking lost its primary joint";
    final group = [primary];
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in model.couplings) {
        var leader = false;
        var follower = false;
        for (joint in group) {
          if (joint.id == coupling.leader) leader = true;
          if (joint.id == coupling.follower) follower = true;
        }
        if (!leader && !follower) continue;
        if (!leader || coupling.ratio != 1 || coupling.offset != 0 || coupling.stiffness != 0
          || coupling.backlash != 0 || coupling.drag != 0 || coupling.efficiency != 1) {
          throw "Ram braking needs independent rigid unit couplings";
        }
        if (!follower) {
          var next:Null<Joint> = null;
          for (joint in model.joints) {
            if (joint.id == coupling.follower) next = joint;
          }
          if (next == null) throw "Ram braking lost a coupled joint";
          group.push(next);
          changed = true;
        }
      }
    }
    for (joint in group) {
      var incoming = 0;
      for (coupling in model.couplings) {
        if (coupling.follower == joint.id) incoming++;
      }
      if (incoming != (joint == primary ? 0 : 1)) throw "Ram braking needs a coupling tree";
    }
    for (joint in model.joints) {
      if (joint.child == primary.parent) throw "Ram braking needs root-mounted sliders";
    }
    final axis = direction(primary);
    var mass = 0.0;
    var force = 0.0;
    var speed:Null<Float> = null;
    var channelA:Null<String> = null;
    var channelB:Null<String> = null;
    final seen:Array<String> = [];
    for (joint in group) {
      if (joint.type != Prismatic || joint.parent != primary.parent || direction(joint).sub(axis).norm() > 1e-10)
        throw "Ram braking needs parallel root-mounted prismatic joints";
      // Independent descendants would require a configuration-dependent mass matrix.
      final frontier = [joint.child];
      while (frontier.length > 0) {
        final link = frontier.pop();
        if (link == null) continue;
        if (seen.contains(link.id)) throw "Ram braking subtrees overlap";
        seen.push(link.id);
        if (!Math.isFinite(link.mass) || link.mass < 0) throw "Ram braking needs finite nonnegative link masses";
        mass += link.mass;
        for (child in model.joints) {
          if (child.parent == link) {
            if (child.type != Fixed) throw "Ram braking needs rigid carried subtrees";
            frontier.push(child.child);
          }
        }
      }
      if (!Math.isFinite(joint.armature) || joint.armature < 0)
        throw "Ram braking needs finite nonnegative armature";
      mass += joint.armature;
      var drives = 0;
      for (actuator in model.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(target, ratio, offset):
            if (target != joint.id) continue;
            final cylinder = actuator.drive?.cylinder();
            if (cylinder == null || cylinder.hydraulic() == null || cylinder.extendSign != 1 || !Math.isFinite(ratio)
              || ratio == 0 || !Math.isFinite(offset)) {
              throw "Ram braking needs direct downward-positive hydraulic cylinders";
            }
            if (cylinder.channelB == null) throw "Ram braking needs a closed-centre valve";
            if (channelA == null) {
              channelA = cylinder.channelA;
              channelB = cylinder.channelB;
            } else if (channelA != cylinder.channelA || channelB != cylinder.channelB)
              throw "Ram braking needs one shared valve";
            final returning = cylinder.returningSpeed() * 1000;
            if (!Math.isFinite(returning) || returning <= 0
              || (speed != null && Math.abs(speed - returning) > 1e-10)) {
              throw "Ram braking needs equal positive return speeds";
            }
            speed = returning;
            // Cylinder process bindings already carry SI force and speed. The transmission
            // ratio may convert assembly millimetres; it does not multiply this force.
            final ceiling = Math.max(cylinder.extensionForce(), cylinder.retractionForce());
            if (!Math.isFinite(ceiling) || ceiling <= 0) throw "Ram braking needs positive cylinder force";
            force += ceiling;
            drives++;
        }
      }
      if (drives != 1) throw "Ram braking needs one cylinder per coupled slider";
    }
    if (!(mass > 0) || !Math.isFinite(mass + force) || speed == null)
      throw "Ram braking has no finite moving mass or force";
    return PressRamBraking(mass, force, speed, [for (joint in group) joint.id]);
  }

  static function direction(joint:Joint):Vec3 {
    final q = joint.parentFrameRotation;
    return Quat(q[0], q[1], q[2], q[3]).rotate(Vec3(joint.axis[0], joint.axis[1], joint.axis[2])).normalized();
  }

  /** Conditional engineering bound in mm. Callers must establish each upper bound and rigid-group validity. */
  public function stopTravelMm(speedUpperMmPerSecond:Float,
      delaySeconds:Float,
      physicsStepSeconds:Float,
      gravityUpperMps2:Float,
      adverseContactForceUpperN:Float,
      positionErrorMm:Float):Float {
    for (value in [
      speedUpperMmPerSecond,
      delaySeconds,
      physicsStepSeconds,
      gravityUpperMps2,
      adverseContactForceUpperN,
      positionErrorMm
    ]) {
      if (!Math.isFinite(value) || value < 0) throw "Ram stopping bounds must be finite and nonnegative";
    }
    if (speedUpperMmPerSecond < returnSpeedMmPerSecond || physicsStepSeconds <= 0)
      throw "Ram stopping bound must cover return speed and a positive integration interval";
    final available = neutralForceN - movingMassKg * gravityUpperMps2 - adverseContactForceUpperN;
    if (!(available > 0)) throw "Ram has no proven positive braking force after adverse loads";
    final speed = speedUpperMmPerSecond * 0.001;
    final travel = (speed * (delaySeconds + physicsStepSeconds) + speed * speed * movingMassKg / (2 * available)) * 1000
      + positionErrorMm;
    if (!Math.isFinite(travel)) throw "Ram stopping travel is not finite";
    return travel;
  }
}
