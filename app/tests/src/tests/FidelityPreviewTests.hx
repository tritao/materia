package tests;

import materia.machine.process.preview.KinematicPreview;
import materia.motion.MotionOptions;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.JointKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.trajectory.ValidationLimits;
import materia.process.session.ServoGravityFeedforward;
import materia.project.CanonicalJson;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationSpace;
import materia.sim.SimulationFidelity;
import std.Int64;

@:access(app.project.ProjectDocumentSession)
class FidelityPreviewTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function until(cursor:KinematicPreview, done:() -> Bool):Void {
    final deadline = std.time.Clock.unixTime() + 30.0;
    while (!done() && std.time.Clock.unixTime() < deadline) {
      cursor.pump();
      std.time.Clock.sleep(0.001);
    }
    check(cursor.failure == null, 'preview failed: ${cursor.failure}');
    check(done(), "preview timed out");
  }

  /**
   * Regression guard against 200% double gravity compensation: when native `sim_mujoco`
   * applies substep `servoGravityCompensation > 0`, `ServoGravityFeedforward.of` must skip
   * that joint instead of adding a second Haxe-side `GravityTorques` feedforward.
   */
  static function checkServoGravityFeedforwardGuard():Void {
    final model = RobotModel("servo-gravity-guard");
    final base = model.addLink(Link("base"));
    final arm = model.addLink(Link("arm"));
    arm.mass = 2.0;
    final joint = model.addJoint(Joint("lift", JointType.Prismatic, base, arm));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits = JointLimits(-0.5, 0.5, 1.0, 100.0, 10.0);
    final actuator = Actuator("servo-lift", 100.0, 1.0, SimpleTransmission("lift", 1.0, 0.0)) {
      drive = ServoDrive(10.0, 20.0, 100.0, 200.0, 1e-4, 16384),
      positionLoopRate = 4000.0,
      servoBandwidthHz = 30.0,
      servoDampingRatio = 1.0
    };
    model.addActuator(actuator);
    final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());
    check(blueprint.joints[0].servoStiffness > 0.0, "servo joint compiles positive stiffness");
    check(blueprint.joints[0].servoGravityCompensation > 0.0,
      "modeled servo joint enables native substep gravity compensation");
    final space = SimulationSpace.create(SimulationSpace.DETERMINISTIC, 0.01);
    final simulation = Simulation.inSpace(space);
    defer {
      simulation.dispose();
      space.dispose();
    }
    final runtime = simulation.addRobot(blueprint);
    check(ServoGravityFeedforward.of(simulation, 0, runtime, model, blueprint) == null,
      "joints with native servoGravityCompensation > 0 must not receive duplicate Haxe feedforward");
    blueprint.joints[0].servoGravityCompensation = 0.0;
    check(ServoGravityFeedforward.of(simulation, 0, runtime, model, blueprint) != null,
      "servo joints without native gravity compensation retain Haxe feedforward");
  }

  public static function run():Void {
    checkServoGravityFeedforwardGuard();
    final limits = ValidationLimits(1, Int64.ofInt(1), Int64.ofInt(0));
    limits.position(0, -1, 1);
    limits.velocity(0, 1);
    limits.acceleration(0, 10);
    limits.jerk(0, 1000);
    final compiler = ProgramCompiler(JointKinematics(1),
      limits,
      "preview",
      {
        maxVelocity: [1],
        maxAcceleration: [10],
        maxJerk: [1000],
        jerkProvenance: ["test"],
        startTolerances: StartTolerances.uniform(1, 1e-9, 1e-8, 1e-7)
      });
    final program = MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.1]), MotionOptions(), Blend.ExactStop),
      MotionOp.WaitInput("ready", Equals(materia.motion.event.EventValue.Digital(true)), 10.0),
      MotionOp.MoveJ(MoveTarget.JointTarget([0.2]), MotionOptions(), Blend.ExactStop)
    ]);
    var posed = [0.0];
    final cursor = KinematicPreview(compiler, program, [0], positions -> posed = positions);
    {
      defer cursor.dispose();
      cursor.seek(0.05);
      until(cursor, () -> !cursor.playing);
      check(Math.abs(cursor.time - 0.05) < 1e-9, "seek lands at the requested plan clock");
      final earlier = posed[0];
      check(earlier > 0 && earlier < 0.1, "preview uses a polynomial interior sample");
      cursor.resume();
      until(cursor, () -> cursor.barrier != null);
      check(!cursor.completed && Math.abs(posed[0] - 0.1) < 1e-9, "input wait blocks at the stopped endpoint");
      final waited = cursor.time;
      cursor.resume();
      cursor.pump();
      check(cursor.time == waited, "resume cannot manufacture input evidence");
      cursor.assumeInput();
      until(cursor, () -> cursor.completed);
      check(Math.abs(posed[0] - 0.2) < 1e-9, "explicit geometry assumption releases the next motion");
      final duration = cursor.time;
      cursor.seek(0);
      check(cursor.time == 0 && posed[0] == 0, "backward scrub restores the authored reference");
      cursor.seek(0.05);
      until(cursor, () -> !cursor.playing);
      check(posed[0] == earlier, "backward replay preserves the exact polynomial sample");
      check(cursor.furthest == duration, "scrubbing retains only a scalar range, not plan history");
      final destination = duration - 0.01;
      cursor.seek(destination);
      until(cursor, () -> cursor.barrier != null);
      cursor.assumeInput();
      until(cursor, () -> !cursor.playing);
      check(Math.abs(cursor.time - destination) < 1e-9, "input acknowledgement preserves a finite scrub destination");
      var failed = false;
      try cursor.seek(Math.NaN) catch (_:Exception) failed = true;
      check(failed, "invalid scrub times are refused");
      check(cursor.fidelity == SimulationFidelity.Kinematic, "geometry is explicitly classified");
    }
    cursor.dispose();
    var samples:Array<String> = [];
    final material = KinematicPreview(compiler, program, [0], _ -> {}, sample -> samples.push(CanonicalJson.write({
      time: Int64.toStr(sample.timeNs),
      elapsed: Int64.toStr(sample.elapsedNs),
      q: sample.state.positions
    })), () -> samples = []);
    {
      defer material.dispose();
      material.seek(0.053);
      until(material, () -> !material.playing);
      final direct = samples.join(";");
      material.seek(0);
      for (time in [0.011, 0.037, 0.053]) {
        material.seek(time);
        until(material, () -> !material.playing);
      }
      check(samples.join(";") == direct, "material clocks and polynomial samples do not depend on forward scrub stops");
    }
    final world = materia.robot.world.RobotWorld();
    final simulation = materia.machine.sim.ui.ApplicationSimulation(world,
      materia.machine.sim.ui.ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    check(simulation.fidelityLabel() == "Physical", "default simulation remains physical");
    simulation.setFidelity(SimulationFidelity.Ideal);
    final candidate = simulation.preparationTarget();
    check(candidate.fidelity == SimulationFidelity.Ideal, "background preparation carries selected fidelity");
    candidate.dispose();
    final configuration = materia.machine.sim.ui.SensorConfiguration();
    final scene = app.scene.EditorScene([]);
    check(simulation.rebuild(configuration, scene), "Ideal application build: " + simulation.error);
    final ideal = simulation.activeSession();
    if (ideal == null) throw "Ideal application build installed no session";
    check(ideal.fidelity == SimulationFidelity.Ideal, "application construction passes Ideal to the backend");
    simulation.setFidelity(SimulationFidelity.Physical);
    check(simulation.pending(configuration, scene) && simulation.fidelityLabel() == "Ideal",
      "pending Physical selection cannot relabel the active Ideal session");
    check(simulation.rebuild(configuration, scene), "Physical application rebuild: " + simulation.error);
    final physical = simulation.activeSession();
    if (physical == null) throw "Physical rebuild installed no session";
    check(physical.fidelity == SimulationFidelity.Physical, "a fidelity change rebuilds the actual world");
    simulation.clear();
    configuration.dispose();
    scene.dispose();
    simulation.setBackend(materia.machine.sim.ui.ApplicationSimulation.DETERMINISTIC);
    check(simulation.fidelityLabel() == "Test", "diagnostic backend cannot be labelled Ideal");
    simulation.dispose();
    world.close();
    check(materia.motion.robot.ProgramPlanner.shutdown() == 0, "preview planners retired");
    println("Fidelity preview tests passed");
  }
}
