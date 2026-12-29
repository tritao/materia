package materia.sim.commands;

import materia.sim.commands.SimulationCommandService;
import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import nativekit.sim.SimWorld;
import nativekit.sim.SimulationCheck;
import std.rpc.ServiceDispatch.ProgressReporter;

/** A session with the world and the scene it runs in, which it owns. */
private class HeadlessSimulation implements std.Disposable {
  /** The bodies made in `session`, which owns them. */
  @:borrowed public final bodies:Map<String, SimObject> = [];

  function new(final scene:Scene, final world:SimWorld, public final session:SimSession) {}

  public static function create(timestep:Float, gravity:Float):HeadlessSimulation {
    final scene = Scene.create();
    try {
      final world = SimWorld(scene, {timestep: timestep, gravity: [0.0, 0.0, gravity]});
      try return HeadlessSimulation(scene, world, SimSession(scene, world.nativeHandle()))
      catch (error:Exception) {
        world.dispose();
        throw error;
      }
    } catch (error:Exception) {
      scene.dispose();
      throw error;
    }
  }

  public function dispose():Void {
    session.dispose();
    world.dispose();
    scene.dispose();
  }
}

/** Holds a headless simulation and carries out the simulation commands on it. */
class SimulationCommandHandler implements SimulationCommandService implements std.Disposable {
  static inline final MAX_TICKS = 100000;
  /** The most reports of progress one step makes. */
  static inline final MAX_REPORTS = 100;

  var simulation:Null<HeadlessSimulation>;

  public function new() {}

  public function dispose():Void {
    simulation?.dispose();
    simulation = null;
  }

  function current():Result<HeadlessSimulation, SimulationCommandError> {
    final open = simulation;
    return open == null
      ? Err(SimulationCommandError("no_simulation", "Create a simulation first")) : Ok(open);
  }

  public function create(request:CreateSimulationRequest):Result<SimulationState, SimulationCommandError> {
    if (!Math.isFinite(request.timestep) || request.timestep <= 0 || !Math.isFinite(request.gravity)) {
      return Err(SimulationCommandError("invalid_settings",
        "A simulation needs a positive timestep and finite gravity"));
    }
    final made = try attempt(() -> HeadlessSimulation.create(request.timestep, request.gravity));
    dispose();
    simulation = made;
    return Ok(state(made));
  }

  public function inspect():Result<SimulationState, SimulationCommandError> return Ok(state(try current()));

  public function addBody(request:AddBodyRequest):Result<SimulatedBody, SimulationCommandError> {
    final open = try current();
    final id = request.body;
    final mass = request.mass;
    final at = request.pose;
    if (id == "" || open.bodies.exists(id)) {
      return Err(SimulationCommandError("body_exists",
        id == "" ? "A body needs an ID" : 'There is already a body "$id"'));
    }
    if (request.motion == Dynamic && mass == null)
      return Err(SimulationCommandError("missing_mass", 'Dynamic body "$id" needs a mass'));
    final object = try attempt(() -> {
      final pose = Transform3.checked(Transform3(at.x, at.y, at.z, at.qx, at.qy, at.qz, at.qw), "Body pose");
      final shape = switch request.shape {
        case Box(size): SimShape.box(size.x / 2, size.y / 2, size.z / 2);
        case Sphere(size): SimShape.sphere(size.radius);
        case Cylinder(size): SimShape.cylinder(size.radius, size.height);
      };
      final motion = switch request.motion {
        case Static: MotionType.Static;
        case Kinematic: MotionType.Kinematic;
        case Dynamic: MotionType.Dynamic;
      };
      // Ticks seal the session; a stopped one takes new bodies and keeps its clock.
      open.session.stop();
      return open.session.createObject(motion, shape, pose, mass ?? 0.0);
    });
    open.bodies.set(id, object);
    return describe(open, id, object);
  }

  public function listBodies():Result<SimulatedBodies, SimulationCommandError> {
    final open = try current();
    final listed:Array<SimulatedBody> = [];
    for (id => object in open.bodies) listed.push(try describe(open, id, object));
    return Ok(SimulatedBodies(listed));
  }

  public function inspectBody(request:BodyRequest):Result<SimulatedBody, SimulationCommandError> {
    final open = try current();
    final object = open.bodies.get(request.body);
    return object == null ? Err(SimulationCommandError("unknown_body", 'No body "${request.body}"'))
      : describe(open, request.body, object);
  }

  public function step(request:StepSimulationRequest,
      ?progress:ProgressReporter):Result<SimulationState, SimulationCommandError> {
    final open = try current();
    if (request.ticks < 1 || request.ticks > MAX_TICKS)
      return Err(SimulationCommandError("invalid_ticks", 'A step is 1 to $MAX_TICKS ticks'));
    final ticks = request.ticks;
    final stride = Math.ceil(ticks / MAX_REPORTS);
    var done = 0;
    while (done < ticks) {
      final next = (done + stride).min(ticks);
      _ = try attempt(() -> {
        for (_ in done...next) open.session.step();
        return true;
      });
      done = next;
      progress?.report(done, ticks);
    }
    return Ok(state(open));
  }

  public function reset():Result<SimulationState, SimulationCommandError> {
    final open = try current();
    _ = try attempt(() -> {
      open.session.stop();
      open.session.reset();
      return true;
    });
    return Ok(state(open));
  }

  /** The bindings throw the status of a native call that failed. */
  static function attempt<T>(call:() -> T):Result<T, SimulationCommandError> {
    try return Ok(call()) catch (error:Exception)
      return Err(SimulationCommandError("simulation_failed", error.message));
  }

  static function state(open:HeadlessSimulation):SimulationState {
    final session = open.session;
    return SimulationState(SimulationCheck.label(session.fidelity), session.fixedTimestep(),
      session.stepIndex().toInt(), session.simulationTime(), open.bodies.size());
  }

  static function describe(open:HeadlessSimulation, id:String,
      object:SimObject):Result<SimulatedBody, SimulationCommandError> return attempt(() -> {
        final frame = open.session.capture();
        defer frame.dispose();
        final now = frame.bodyState(open.session.objectBody(object)), pose = now.pose;
        return SimulatedBody(id, switch object.motion {
          case MotionType.Static: Static;
          case MotionType.Kinematic: Kinematic;
          case _: Dynamic;
        }, SimulationPose(pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw),
          SimulationVector(now.linearVelocityX, now.linearVelocityY, now.linearVelocityZ),
          SimulationVector(now.angularVelocityX, now.angularVelocityY, now.angularVelocityZ));
      });
}
