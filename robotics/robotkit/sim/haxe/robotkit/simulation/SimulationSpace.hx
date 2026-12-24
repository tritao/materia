package robotkit.simulation;

import NativeKitSim;
import nativekit.scene.Scene;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimWorld;
import nativekit.sim.SimWorldOptions;
import robotkit.runtime.RobotRuntimeBlueprint;

/**
 * The scene, physics world, and SimKit session one simulation runs in.
 * Robots (through Simulation.inSpace()), environment props, and people all
 * join the session. Shared by the app and by anything else that needs to own
 * a session end to end, such as a test.
 */
class SimulationSpace implements std.Disposable {
  /** The deterministic, dependency-free test backend. */
  public static inline var DETERMINISTIC:Int = 0;
  /** The MuJoCo backend; must be built in. */
  public static inline var MUJOCO:Int = 1;

  public final session:SimSession;
  /** Backend selected when this space was created; sensor contracts use it to reject unsupported observations. */
  public final backend:Int;
  final scene:Scene;
  final releaseWorld:Void->Void;
  final configureWorld:(Int, Int) -> Void;
  var requiredSubsteps:Int;
  var integrator:Int;
  final timestep:Float;
  var disposed:Bool = false;

  function new(scene:Scene,
      session:SimSession,
      releaseWorld:Void->Void,
      configureWorld:(Int, Int) -> Void,
      timestep:Float,
      substeps:Int,
      backend:Int,
      integrator:Int) {
    this.scene = scene;
    this.session = session;
    this.releaseWorld = releaseWorld;
    this.configureWorld = configureWorld;
    this.timestep = timestep;
    this.requiredSubsteps = substeps;
    this.backend = backend;
    this.integrator = integrator;
  }

  /**
	 * Creates a space on the deterministic test backend or on MuJoCo. Physics
	 * advances `physicsSubsteps` times per tick; `solver` picks the integrator,
	 * friction cone, solver iteration limits and fidelity (unset keeps backend defaults).
	 */
  public static function create(backend:Int,
      timestep:Float, physicsSubsteps:Int = 1, ?solver:SimWorldOptions):SimulationSpace {
    if (backend != MUJOCO && backend != DETERMINISTIC) throw "Unknown simulation backend";
    var noslip = solver == null ? null : solver.noslipIterations;
    if (backend == MUJOCO && noslip == null) noslip = STATIC_FRICTION_ITERATIONS;
    var options:SimWorldOptions = {
      timestep: timestep,
      physicsSubsteps: physicsSubsteps,
      fidelity: solver == null ? null : solver.fidelity,
      integrator: solver == null ? null : solver.integrator,
      frictionCone: solver == null ? null : solver.frictionCone,
      solverIterations: solver == null ? null : solver.solverIterations,
      lineSearchIterations: solver == null ? null : solver.lineSearchIterations,
      frictionImpedanceRatio: solver == null ? null : solver.frictionImpedanceRatio,
      noslipIterations: noslip,
      solverTolerance: solver == null ? null : solver.solverTolerance,
      arenaMemoryBytes: solver == null ? null : solver.arenaMemoryBytes
    };
    var scene = Scene.create();
    var integrator = options.integrator == null ? NativeKitSimConstants.NKSIM_INTEGRATOR_DEFAULT : options.integrator;
    try {
      if (backend == MUJOCO) {
        var world = MujocoSimWorld.create(scene, options);
        return new SimulationSpace(scene,
          new SimSession(scene, world.nativeHandle()),
          world.dispose,
          world.configureIntegration,
          timestep,
          physicsSubsteps,
          backend,
          integrator);
      }
      var world = new SimWorld(scene, options);
      return new SimulationSpace(scene,
        new SimSession(scene, world.nativeHandle()),
        world.dispose,
        world.configureIntegration,
        timestep,
        physicsSubsteps,
        backend,
        integrator);
    } catch (error:Exception) {
      scene.dispose();
      throw error;
    }
  }

  /** Derives integration from the drive loops and their mechanical loads. */
  public function requireDrives(blueprint:RobotRuntimeBlueprint):Void {
    // The pneumatic interval resolves MuJoCo's compliant end-stop floor, not
    // the diagnostic backend's exact joint limits and target projections.
    var interval = session.modelLayers.dynamics ? blueprint.pneumaticStabilityInterval() : Math.POSITIVE_INFINITY;
    // Motor compliance and sampling constraints belong to the immutable drive-effects layer.
    // Ideal rigid sources and diagnostic Test dynamics do not integrate these physical springs.
    if (session.modelLayers.driveEffects) {
      var rate = blueprint.fastestPositionLoopRate();
      interval = Math.min(interval, blueprint.servoStabilityInterval(false));
      if (rate != null) interval = Math.min(interval, 1.0 / rate);
      // A servo that moves its load through a belt holds only a light rotor and pulley. Their vibration is far faster
      // than anything the load does, so integrate it implicitly rather than resolve it.
      if (Math.isFinite(blueprint.servoStabilityInterval(true))) {
        integrator = NativeKitSimConstants.NKSIM_INTEGRATOR_DISCRETE;
        configureWorld(requiredSubsteps, integrator);
      }
    }
    requireInterval(interval);
  }

  /**
   * Most no-slip friction passes per MuJoCo contact solve, in every MuJoCo world. Soft-contact friction creeps
   * under any tangential load, even far below its limit (a clamped blank crept 0.87 mm under a 120 N cutting
   * load), so the no-slip pass makes static friction hold. The pass stops once its residual meets MuJoCo's
   * tolerance, so the cap costs time only where it is needed. A small scene converges in a few passes, but the
   * machine tending cell's coupled contacts (pads, vise, trays and resting blanks) did not in 10: a gripped
   * blank swung up to 61 mrad about the jaw axis during transport and was seated 124 mrad off. With 100,
   * MuJoCo's own default solver budget, it holds and seats within 0.25 mrad.
   */
  public static inline var STATIC_FRICTION_ITERATIONS:Int = 100;

  /** Steps the world at least this finely (a spring integrated explicitly, a stiff cushion), and implicitly. */
  public function requireInterval(interval:Float):Void {
    if (!Math.isFinite(interval) || !(interval > 0.0)) return;
    requiredSubsteps = Math.max(requiredSubsteps, Math.ceil(timestep / interval)).toInt();
    if (integrator != NativeKitSimConstants.NKSIM_INTEGRATOR_DISCRETE)
      integrator = NativeKitSimConstants.NKSIM_INTEGRATOR_IMPLICIT_FAST;
    configureWorld(requiredSubsteps, integrator);
  }

  /** Resolves authored positive contact time constants without MuJoCo's two-step safety floor changing them. */
  public function requireContact(surface:robotkit.model.CollisionShape.ContactSurface):Void {
    var issue = surface.validate();
    if (issue != null) throw 'Simulation contact: $issue';
    requireConstraintInterval(surface.contactTimeConstant);
  }

  /** Joint stops have the same two-step resolution requirement as shape contacts. */
  public function requireStops(blueprint:RobotRuntimeBlueprint):Void {
    for (joint in blueprint.joints) requireConstraintInterval(joint.limitTimeConstant);
  }

  function requireConstraintInterval(timeConstant:Float):Void {
    if (!Math.isFinite(timeConstant)
      || timeConstant < 0) throw "Simulation constraint time constant must be finite and non-negative";
    if (timeConstant == 0 || !session.modelLayers.dynamics) return;
    var requested = 2.0 * timestep / timeConstant;
    if (!Math.isFinite(requested) || requested
      > 2147483647.0) throw "Simulation constraint time constant needs an unrepresentable number of physics substeps";
    var substeps = Math.ceil(requested);
    if (substeps <= requiredSubsteps) return;
    requiredSubsteps = substeps;
    configureWorld(requiredSubsteps, integrator);
  }

  /** Releases the session, then the world it borrowed, then the scene. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    session.dispose();
    releaseWorld();
    scene.dispose();
  }
}
