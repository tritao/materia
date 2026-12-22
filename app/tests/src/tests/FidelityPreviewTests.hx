package tests;

import app.KinematicPreview;
import app.ServoGravityFeedforward;
import materia.project.CanonicalJson;
import motionkit.MotionOptions;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.JointKinematics;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.ValidationLimits;
import nativekit.sim.SimulationFidelity;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.ServoDrive;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import robotkit.profile.RobotProfile;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationSpace;
import std.Int64;

@:access(app.ProjectDocumentSession)
class FidelityPreviewTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function until(cursor:KinematicPreview, done:Void->Bool):Void {
    var deadline = std.time.Clock.unixTime() + 30.0;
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
    var model = new RobotModel("servo-gravity-guard");
    var base = model.addLink(new Link("base"));
    var arm = model.addLink(new Link("arm"));
    arm.mass = 2.0;
    var joint = model.addJoint(new Joint("lift", JointType.Prismatic, base, arm));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits = new JointLimits(-0.5, 0.5, 1.0, 100.0, 10.0);
    var actuator = new Actuator("servo-lift", 100.0, 1.0, SimpleTransmission("lift", 1.0, 0.0));
    actuator.drive = new ServoDrive(10.0, 20.0, 100.0, 200.0, 1e-4, 16384);
    actuator.positionLoopRate = 4000.0;
    actuator.servoBandwidthHz = 30.0;
    actuator.servoDampingRatio = 1.0;
    model.addActuator(actuator);
    var blueprint = RobotRuntimeCompiler.compile(model, new RobotProfile());
    check(blueprint.joints[0].servoStiffness > 0.0, "servo joint compiles positive stiffness");
    check(blueprint.joints[0].servoGravityCompensation > 0.0,
      "modeled servo joint enables native substep gravity compensation");
    var space = SimulationSpace.create(SimulationSpace.DETERMINISTIC, 0.01);
    var simulation = Simulation.inSpace(space);
    try {
      var runtime = simulation.addRobot(blueprint);
      check(ServoGravityFeedforward.of(simulation, 0, runtime, model, blueprint) == null,
        "joints with native servoGravityCompensation > 0 must not receive duplicate Haxe feedforward");
      blueprint.joints[0].servoGravityCompensation = 0.0;
      check(ServoGravityFeedforward.of(simulation, 0, runtime, model, blueprint) != null,
        "servo joints without native gravity compensation retain Haxe feedforward");
    } catch (error:Exception) {
      simulation.dispose();
      space.dispose();
      throw error;
    }
    simulation.dispose();
    space.dispose();
  }

  public static function run():Void {
    checkServoGravityFeedforwardGuard();
    var limits = new ValidationLimits(1, Int64.ofInt(1), Int64.ofInt(0));
    limits.position(0, -1, 1);
    limits.velocity(0, 1);
    limits.acceleration(0, 10);
    limits.jerk(0, 1000);
    var compiler = new ProgramCompiler(new JointKinematics(1),
      limits,
      "preview",
      [1],
      [10],
      [1000],
      ["test"],
      StartTolerances.uniform(1, 1e-9, 1e-8, 1e-7));
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.1]), new MotionOptions(), Blend.ExactStop),
      MotionOp.WaitInput("ready", Equals(motionkit.event.EventValue.Digital(true)), 10.0),
      MotionOp.MoveJ(MoveTarget.JointTarget([0.2]), new MotionOptions(), Blend.ExactStop)
    ]);
    var posed = [0.0];
    var cursor = new KinematicPreview(compiler, program, [0], positions -> posed = positions);
    try {
      cursor.seek(0.05);
      until(cursor, () -> !cursor.playing);
      check(Math.abs(cursor.time - 0.05) < 1e-9, "seek lands at the requested plan clock");
      var earlier = posed[0];
      check(earlier > 0 && earlier < 0.1, "preview uses a polynomial interior sample");
      cursor.resume();
      until(cursor, () -> cursor.barrier != null);
      check(!cursor.completed && Math.abs(posed[0] - 0.1) < 1e-9, "input wait blocks at the stopped endpoint");
      var waited = cursor.time;
      cursor.resume();
      cursor.pump();
      check(cursor.time == waited, "resume cannot manufacture input evidence");
      cursor.assumeInput();
      until(cursor, () -> cursor.completed);
      check(Math.abs(posed[0] - 0.2) < 1e-9, "explicit geometry assumption releases the next motion");
      var duration = cursor.time;
      cursor.seek(0);
      check(cursor.time == 0 && posed[0] == 0, "backward scrub restores the authored reference");
      cursor.seek(0.05);
      until(cursor, () -> !cursor.playing);
      check(posed[0] == earlier, "backward replay preserves the exact polynomial sample");
      check(cursor.furthest == duration, "scrubbing retains only a scalar range, not plan history");
      var destination = duration - 0.01;
      cursor.seek(destination);
      until(cursor, () -> cursor.barrier != null);
      cursor.assumeInput();
      until(cursor, () -> !cursor.playing);
      check(Math.abs(cursor.time - destination) < 1e-9, "input acknowledgement preserves a finite scrub destination");
      var failed = false;
      try cursor.seek(Math.NaN) catch (_:Exception) failed = true;
      check(failed, "invalid scrub times are refused");
      check(cursor.fidelity == SimulationFidelity.Kinematic, "geometry is explicitly classified");
    } catch (error:Exception) {
      cursor.dispose();
      throw error;
    }
    cursor.dispose();
    cursor.dispose();
    var samples:Array<String> = [];
    var material = new KinematicPreview(compiler, program, [0], _ -> {}, sample -> samples.push(CanonicalJson.write({
      time: Int64.toStr(sample.timeNs),
      elapsed: Int64.toStr(sample.elapsedNs),
      q: sample.state.positions
    })), () -> samples = []);
    try {
      material.seek(0.053);
      until(material, () -> !material.playing);
      var direct = samples.join(";");
      material.seek(0);
      for (time in [0.011, 0.037, 0.053]) {
        material.seek(time);
        until(material, () -> !material.playing);
      }
      check(samples.join(";") == direct, "material clocks and polynomial samples do not depend on forward scrub stops");
    } catch (error:Exception) {
      material.dispose();
      throw error;
    }
    material.dispose();
    var world = new robotkit.world.RobotWorld();
    var simulation = new app.ApplicationSimulation(world, app.ApplicationSimulation.MUJOCO);
    check(simulation.fidelityLabel() == "Physical", "default simulation remains physical");
    simulation.setFidelity(SimulationFidelity.Ideal);
    var candidate = simulation.preparationTarget();
    check(candidate.fidelity == SimulationFidelity.Ideal, "background preparation carries selected fidelity");
    candidate.dispose();
    var configuration = new app.SensorConfiguration();
    var scene = new app.EditorScene([]);
    check(simulation.rebuild(configuration, scene), "Ideal application build: " + simulation.error);
    var ideal = simulation.activeSession();
    if (ideal == null) throw "Ideal application build installed no session";
    check(ideal.fidelity == SimulationFidelity.Ideal, "application construction passes Ideal to the backend");
    simulation.setFidelity(SimulationFidelity.Physical);
    check(simulation.pending(configuration, scene) && simulation.fidelityLabel() == "Ideal",
      "pending Physical selection cannot relabel the active Ideal session");
    check(simulation.rebuild(configuration, scene), "Physical application rebuild: " + simulation.error);
    var physical = simulation.activeSession();
    if (physical == null) throw "Physical rebuild installed no session";
    check(physical.fidelity == SimulationFidelity.Physical, "a fidelity change rebuilds the actual world");
    simulation.clear();
    configuration.dispose();
    scene.dispose();
    simulation.setBackend(app.ApplicationSimulation.DETERMINISTIC);
    check(simulation.fidelityLabel() == "Test", "diagnostic backend cannot be labelled Ideal");
    simulation.dispose();
    world.close();
    check(motionkit.robot.ProgramPlanner.shutdown() == 0, "preview planners retired");
    println("Fidelity preview tests passed");
  }
}
