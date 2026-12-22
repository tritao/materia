package app;

import materia.project.CanonicalJson;
import nativekit.scene.Scene;
import nativekit.sim.KinematicSession;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import nativekit.sim.SimulationFidelity;
import spatialkit.Transform3;
import std.Int64;

/** Periodic geometry contract, not a force or continuous-clearance certificate. */
class CrossLevelGeometryTests {
  public static function run():Void {
    for (level in [SimulationFidelity.Ideal, SimulationFidelity.Physical]) for (substeps in [2, 4]) falling(level,
      substeps);
  }

  static function falling(level:SimulationFidelity, substeps:Int):Void {
    var dt = 0.002, gravity = 9.81;
    var reference = new KinematicSession<Transform3>(ns -> {
      var t = Int64.toFloat(ns) * 1e-9;
      return new Transform3(0.0, 0.0, 1.0 - 0.5 * gravity * t * t);
    });
    var scene = Scene.create();
    var world = MujocoSimWorld.create(scene,
      {timestep: dt, physicsSubsteps: substeps, gravity: [0.0, 0.0, -gravity], fidelity: level});
    var session = new SimSession(scene, world.nativeHandle());
    try {
      var check = session.acceptance("cross-level free-fall geometry", level);
      var body = session.createObject(MotionType.Dynamic, SimShape.box(0.01, 0.01, 0.01), new Transform3(0, 0, 1), 1);
      var peak = 0.0;
      for (tick in 1...101) {
        session.step();
        var t = tick * dt;
        var commanded = reference.seek(Int64.ofInt(tick * 2000000));
        var observed = session.objectPose(body);
        // Constant acceleration, semi-implicit Euler: the exact integration
        // displacement from the continuous curve is -g*t*h/2. Roundoff budget
        // scales with the number of substeps and magnitude, not measured error.
        var integration = gravity * t * (dt / substeps) / 2;
        var roundoff = 128 * 2.220446049250313e-16 * tick * substeps * (1 + gravity * t * t);
        var deviation = commanded.z - observed.z;
        check.check(Math.abs(deviation - integration) <= roundoff, "derived integration residual at tick " + tick);
        check.check(Math.abs(observed.x - commanded.x) <= roundoff && Math.abs(observed.y - commanded.y) <= roundoff,
          "transverse geometry agrees at tick " + tick);
        peak = Math.max(peak, Math.abs(deviation));
      }
      println("CROSS_LEVEL_GEOMETRY " + CanonicalJson.write({
        level: nativekit.sim.SimulationCheck.label(level),
        substeps: substeps,
        peakDeviation: peak,
        predicted: gravity * 0.2 * (dt / substeps) / 2
      }));
    } catch (error:Exception) {
      session.dispose();
      world.dispose();
      scene.dispose();
      reference.dispose();
      throw error;
    }
    session.dispose();
    world.dispose();
    scene.dispose();
    reference.dispose();
  }
}
