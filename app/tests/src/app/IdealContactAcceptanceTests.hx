package app;

import materia.project.CanonicalJson;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import nativekit.sim.SimulationFidelity;
import spatialkit.Transform3;

/** Contact-only evidence; deliberately makes no force/servo-accuracy claim. */
class IdealContactAcceptanceTests {
  public static function run():Void {
    var scene = Scene.create();
    var world = MujocoSimWorld.create(scene,
      {timestep: 0.01, physicsSubsteps: 2, gravity: [0.0, 0.0, -9.81], fidelity: SimulationFidelity.Ideal});
    var session = new SimSession(scene, world.nativeHandle());
    try {
      var acceptance = session.acceptance("gravity-supported object", SimulationFidelity.Ideal);
      var floor = session.createObject(MotionType.Static, SimShape.box(1, 1, 0.1), new Transform3(0, 0, -0.1));
      var box = session.createObject(MotionType.Dynamic, SimShape.box(0.1, 0.1, 0.1), new Transform3(0, 0, 1), 1);
      for (_ in 0...200) session.step();
      var pose = session.objectPose(box);
      acceptance.check(Math.abs(pose.z - 0.1) < 0.005, "the rigid object rests on the floor");
      var rejected = false;
      try session.acceptance("force-search accuracy", SimulationFidelity.Physical) catch (_:Exception) rejected = true;
      acceptance.check(rejected, "Ideal cannot certify force-search accuracy");
      acceptance.check(session.modelLayers.contacts && !session.modelLayers.driveEffects,
        "contact layer remains and authored drive effects are omitted");
      println("IDEAL_CONTACT_RESULT " + CanonicalJson.write(acceptance.result()));
    } catch (error:Exception) {
      session.dispose();
      world.dispose();
      scene.dispose();
      throw error;
    }
    session.dispose();
    world.dispose();
    scene.dispose();
  }
}
