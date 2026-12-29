import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import nativekit.sim.MotionType;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import nativekit.sim.SimWorld;
import nativekit.sim.SimulationFidelity;

/** Runtime smoke for scene ownership, simulation stepping, and Haxe resource cleanup. */
class SimBindingRuntime {
  static function main():Int {
    final scene = Scene.create();
    final transaction = scene.beginTransaction();
    final node = transaction.createNode();
    transaction.setTransform(node, Transform.identity().translated(0.0, 0.0, 10.0));
    final initialChanges = transaction.commitWithChanges();
    initialChanges.dispose();

    final world = SimWorld(scene, {timestep: 0.1, physicsSubsteps: 2, gravity: [0.0, 0.0, -9.81]});
    final body = world.createBody(node, MotionType.Dynamic, 1.0);
    final step = world.step();
    if (std.Int64.toInt(step.stepIndex) != 1 || step.physicsSubsteps != 2) return 1;
    if (step.simulationTime <= 0.0) return 2;
    if (std.Int64.toInt(step.sceneChanges.revision()) < 2) return 3;
    step.sceneChanges.dispose();

    final state = body.state();
    if (state.z >= 10.0 || state.linearVelocityZ >= 0.0) return 4;
    final snapshot = world.snapshot();
    if (snapshot.bodyCount() != 1) return 5;
    final snapshotState = snapshot.bodyAt(0);
    if (snapshotState.z != state.z) return 6;
    snapshot.dispose();

    body.dispose();
    world.dispose();
    scene.dispose();
    return sessionRuntime();
  }

  /** A shared session with a falling object and a keyframed actor. */
  static function sessionRuntime():Int {
    final scene = Scene.create();
    final world = SimWorld(scene, {fidelity: SimulationFidelity.Test, timestep: 0.01, gravity: [0.0, 0.0, -9.81]});
    var rejected = false;
    try {
      final unsupported = SimWorld(scene, {fidelity: SimulationFidelity.Kinematic});
      unsupported.dispose();
    } catch (_:Exception) rejected = true;
    if (!rejected) return 22;
    final session = SimSession(scene, world.nativeHandle());
    if (session.fidelity != SimulationFidelity.Test || !session.modelLayers.testDynamics
      || session.modelLayers.dynamics || session.modelLayers.contacts
      || session.modelLayers.driveEffects) {
      return 21;
    }
    final crate = session.createObject(MotionType.Dynamic, SimShape.box(0.2, 0.2, 0.2), Transform3(3.0, 0.0, 5.0),
      1.0);
    final walker = session.createActor([SimShape.capsule(0.15, 0.8)], [Transform3(0.0, 0.0, 0.6)]);
    walker.pushKeyframe(0.0, [Transform3(0.0, 0.0, 0.6)]);
    walker.pushKeyframe(1.0, [Transform3(1.0, 0.0, 0.6)]);
    for (_ in 0...50) session.step();
    if (std.Int64.toInt(session.stepIndex()) != 50 || Math.abs(session.simulationTime() - 0.5) > 1e-9) return 10;
    var frame = session.capture();
    final walked = frame.actorPose(walker, 0);
    if (Math.abs(walked.x - 0.5) > 1e-6 || Math.abs(walked.z - 0.6) > 1e-6) return 11;
    if (frame.objectPose(crate).z >= 5.0) return 12;
    frame.dispose();
    final hit = session.raycast(Transform3(-1.0, 0.0, 0.6), 1.0, 0.0, 0.0, 10.0);
    if (Math.abs(hit - 1.35) > 1e-6) return 13;
    final originalShape = crate.shape;
    final originalBody = session.objectBody(crate);
    var hostedRefused = false;
    try crate.reconfigure(MotionType.Dynamic, SimShape.box(0.1, 0.1, 0.1),
      0.8) catch (_:Exception) hostedRefused = true;
    if (!hostedRefused || crate.shape != originalShape) return 15;
    session.stop();
    final archived = session.capture();
    final before = archived.objectPose(crate);
    final clock = session.simulationTime();
    final pieces:Array<Array<Float>> = [];
    for (side in 0...2) {
      var vertices:Array<Float> = [];
      for (z in [-0.2, 0.2]) {
        for (y in [-0.2, 0.2]) {
          for (x in (side == 0 ? [-0.2, -0.05] : [0.05, 0.2]))
            vertices = vertices.concat([x, y, z]);
        }
      }
      pieces.push(vertices);
    }
    final compound = SimShape.compoundConvex(pieces);
    final inertia = nativekit.sim.SimInertialProperties([0.0, 0.0, 0.0],
      [
        0.8 * (0.16 + 0.16) / 12.0,
        0.0,
        0.0,
        0.0,
        0.8 * (0.1825 / 12.0 + 0.015625),
        0.0,
        0.0,
        0.0,
        0.8 * (0.1825 / 12.0 + 0.015625)
      ]);
    crate.reconfigure(MotionType.Dynamic, compound, 0.8, null, null, inertia);
    if (crate.shape != compound || crate.motion != MotionType.Dynamic
      || session.objectBody(crate).rawValue != originalBody.rawValue
      || session.simulationTime() != clock) {
      return 16;
    }
    frame = session.capture();
    if (frame.objectPose(crate).z != before.z || crate.overlapsVolume(before, [0.01, 0.01, 0.01])) return 17;
    frame.dispose();
    final primitive = SimShape.box(0.1, 0.1, 0.1);
    crate.reconfigure(MotionType.Dynamic, primitive, 0.8);
    if (crate.shape != primitive || session.objectBody(crate).rawValue != originalBody.rawValue) return 18;
    var invalidRefused = false;
    try crate.reconfigure(MotionType.Dynamic, compound, -1.0) catch (_:Exception) invalidRefused = true;
    if (!invalidRefused || crate.shape != primitive || archived.objectPose(crate).z != before.z) return 19;
    archived.dispose();
    crate.initialConfiguration.restore(crate);
    if (crate.shape != originalShape || session.objectBody(crate).rawValue != originalBody.rawValue
      || session.simulationTime() != clock) {
      return 20;
    }
    session.stop();
    session.reset();
    frame = session.capture();
    if (Math.abs(frame.actorPose(walker, 0).x) > 1e-9 || frame.objectPose(crate).z != 5.0) return 14;
    frame.dispose();
    session.dispose();
    world.dispose();
    scene.dispose();
    return 42;
  }
}
