package materia.robot.simulation;

import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionPair;
import materia.collision.CollisionWorld;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.robot.collision.RobotCollision;
import materia.robot.collision.RobotCollision.RobotCollisionBodies;
import materia.robot.collision.RobotCollision.RobotCollisionOptions;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.model.RobotModel;
import nativekit.sim.SimulationFidelity;
import materia.spatial.Transform3;

/** The same RobotModel's link geometry at commanded joints. Uses the canonical
 * FK/collision adapters; never constructs runtime drives or integrates forces.
 * Owns the supplied query world. Collision queries are discrete geometry at the
 * sampled time, not a claim that the unsampled path is continuously clear. */
class KinematicGeometry implements std.Disposable {
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;
  public final description:CollisionDescription;
  public final build:CollisionBuild;
  final converted:RobotCollisionBodies;
  final state:KinematicState;
  final snapshot:KinematicSnapshot;
  final slots:Array<Int>;
  var disposed = false;

  public function new(final robot:RobotModel, initialPositions:Array<Float>, world:CollisionWorld,
      ?rootPose:Transform3) {
    if (robot == null || initialPositions == null || initialPositions.length != robot.joints.length
      || world == null) {
      throw "Kinematic geometry needs a model, complete joints and collision world";
    }
    if (robot.floatingBase) throw "Kinematic geometry needs an authored fixed root pose";
    final reference = RobotKinematics.compile(robot);
    final ids = [for (joint in robot.joints) joint.id];
    slots = [for (dof in 0...reference.dofCount()) ids.indexOf(reference.dofId(dof))];
    for (value in initialPositions) {
      if (!Math.isFinite(value)) throw "Non-finite kinematic geometry start";
    }
    final options = RobotCollisionOptions(robot.name) {
      reference = [for (slot in slots) initialPositions[slot]],
      rootPose
    };
    description = CollisionDescription(0.0);
    converted = RobotCollision.describe(description, robot, options);
    state = converted.bodies.reference.copy();
    snapshot = KinematicSnapshot(converted.model);
    build = description.build(world);
    update(initialPositions);
  }

  public function update(positions:Array<Float>):Void {
    ensureLive();
    if (positions == null || positions.length != robot.joints.length) throw "Kinematic geometry joint count mismatch";
    for (value in positions) {
      if (!Math.isFinite(value)) throw "Non-finite kinematic geometry state";
    }
    for (dof in 0...slots.length) state.q[dof] = positions[slots[dof]];
    converted.bodies.place(build, state);
    snapshot.evaluate(state);
  }

  public function linkPose(id:String):{position:Array<Float>, rotation:Array<Float>} {
    ensureLive();
    final index = converted.model.bodyIndex(id);
    if (index < 0) throw 'Unknown kinematic link "$id"';
    final pose = snapshot.bodyPose(index);
    return {position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]};
  }

  public function colliding(margin:Float = 0.0):Array<CollisionPair> {
    ensureLive();
    return build.world.colliding(margin);
  }

  function ensureLive():Void {
    if (disposed) throw "Kinematic geometry has been disposed";
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    build.world.dispose();
  }
}
