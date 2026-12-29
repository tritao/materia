import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import nativekit.sim.JointType;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;

/** Runtime smoke for the typed MuJoCo world façade and shared Sim API. */
class MujocoBindingRuntime {
  static function main():Int {
    final scene = Scene.create();
    final transaction = scene.beginTransaction();
    final floorNode = transaction.createNode();
    final node = transaction.createNode();
    transaction.setTransform(floorNode, Transform.identity());
    transaction.setTransform(node, Transform.identity().translated(0.0, 0.0, 2.0));
    final initialChanges = transaction.commitWithChanges();
    initialChanges.dispose();

    final world = MujocoSimWorld.create(scene, {timestep: 0.01, physicsSubsteps: 2, gravity: [0.0, 0.0, -9.81]});
    final floorShape = world.createShapePlane(0.0, 0.0, 1.0, 0.0);
    final shape = world.createShapeBox(0.25, 0.25, 0.25);
    final floor = world.createBody(floorNode, MotionType.Static, 0.0, floorShape);
    final body = world.createBody(node, MotionType.Dynamic, 1.0, shape);
    for (index in 0...300) {
      final step = world.step();
      if (index == 0
        && (std.Int64.toInt(step.stepIndex) != 1 || step.physicsSubsteps != 2 || step.simulationTime <= 0.0)) {
        return 1;
      }
      step.sceneChanges.dispose();
    }

    final state = body.state();
    if (state.z <= 0.1 || state.z >= 0.6 || Math.abs(state.linearVelocityZ) >= 0.2) return 2;
    final snapshot = world.snapshot();
    if (snapshot.bodyCount() != 2) return 3;
    snapshot.dispose();

    body.dispose();
    floor.dispose();
    shape.dispose();
    floorShape.dispose();
    world.dispose();

    final jointTransaction = scene.beginTransaction();
    final baseNode = jointTransaction.createNode();
    final armNode = jointTransaction.createNode();
    jointTransaction.setTransform(baseNode, Transform.identity());
    jointTransaction.setTransform(armNode, Transform.identity().translated(1.0, 0.0, 0.0));
    final jointChanges = jointTransaction.commitWithChanges();
    jointChanges.dispose();

    final jointWorld = MujocoSimWorld.create(scene, {timestep: 0.01, physicsSubsteps: 1, gravity: [0.0, 0.0, 0.0]});
    final armShape = jointWorld.createShapeBox(0.1, 0.1, 0.5);
    final base = jointWorld.createBody(baseNode, MotionType.Static, 0.0);
    final arm = jointWorld.createBody(armNode, MotionType.Dynamic, 1.0, armShape);
    // Zero anchors disagree by one metre. Keep the native rejection;
    // describe the common pivot explicitly instead of moving either body.
    var rejected = false;
    try {
      final invalid = jointWorld.createJoint(JointType.Revolute, base, arm, Transform3(0, 0, 0),
        Transform3(0, 0, 0));
      invalid.dispose();
    } catch (_:Exception) rejected = true;
    if (!rejected) return 5;
    final joint = jointWorld.createJoint(JointType.Revolute, base, arm, Transform3(1, 0, 0), Transform3(0, 0, 0));
    if (arm.state().x != 1.0 || joint.state().position != 0.0) return 6;
    joint.setTargetPosition(0.2, 20.0);
    for (_ in 0...20) {
      final step = jointWorld.step();
      step.sceneChanges.dispose();
    }
    if (joint.state().position <= 0.0) return 4;

    joint.dispose();
    arm.dispose();
    base.dispose();
    armShape.dispose();
    jointWorld.dispose();
    scene.dispose();
    return 42;
  }
}
