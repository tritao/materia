package nativekit.sim.commands;

import std.rpc.ServiceDispatch;

/** Why a simulation command refused: a stable `code` for programs, and a `message` for people. */
@:wire struct SimulationCommandError {
  public final code:String;
  public final message:String;

  /** What a caller over JSON reads, such as `unknown_body: No body "crate"`. */
  public function toString():String return '$code: $message';
}

/** How a body moves. */
@:wire(string) enum BodyMotion {
  /** Never. */
  Static;
  /** Only where it is placed; nothing pushes it. */
  Kinematic;
  /** As forces move it. */
  Dynamic;
}

/** A box by its full sizes, in metres. */
@:wire struct BoxShape {
  @:min(0.000001) @:max(100000) public final x:Float;
  @:min(0.000001) @:max(100000) public final y:Float;
  @:min(0.000001) @:max(100000) public final z:Float;
}

@:wire struct SphereShape {
  /** Metres. */
  @:min(0.000001) @:max(100000) public final radius:Float;
}

/** A cylinder along z, in metres. */
@:wire struct CylinderShape {
  @:min(0.000001) @:max(100000) public final radius:Float;
  @:min(0.000001) @:max(100000) public final height:Float;
}

@:wire enum BodyShape {
  Box(size:BoxShape);
  Sphere(size:SphereShape);
  Cylinder(size:CylinderShape);
}

@:wire struct SimulationVector {
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

/** A position in metres and a rotation as a unit quaternion. */
@:wire struct SimulationPose {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final qx:Float = 0;
  public final qy:Float = 0;
  public final qz:Float = 0;
  public final qw:Float = 1;
}

@:wire struct CreateSimulationRequest {
  /** Seconds one tick advances. */
  @:min(0.00001) @:max(0.1) public final timestep:Float = 0.001;
  /** Acceleration along z, in m/s². */
  @:min(-1000) @:max(1000) public final gravity:Float = -9.81;
}

@:wire struct SimulationState {
  /** What the results may be relied on for: `Test` is simplified dynamics without contacts, for diagnosis only. */
  public final fidelity:String;
  /** Seconds one tick advances. */
  public final timestep:Float;
  /** Ticks since the start or the last reset. */
  public final ticks:Int;
  /** Simulated seconds. */
  public final time:Float;
  public final bodies:Int;
}

@:wire struct AddBodyRequest {
  /** A new ID. */
  @:minLength(1) @:maxLength(200) public final body:String;
  public final shape:BodyShape;
  /** Where it starts, and returns to on a reset. */
  public final pose:SimulationPose;
  public final motion:BodyMotion;
  /** Kilograms, which a dynamic body needs. */
  @:min(0.000001) @:max(1000000000) public final mass:Null<Float> = null;
}

@:wire struct BodyRequest {
  /** The body's ID. */
  @:minLength(1) public final body:String;
}

@:wire struct SimulatedBody {
  public final body:String;
  public final motion:BodyMotion;
  public final pose:SimulationPose;
  /** Metres per second. */
  public final velocity:SimulationVector;
  /** Radians per second. */
  public final angularVelocity:SimulationVector;
}

@:wire struct SimulatedBodies {
  /** In the order they were added. */
  public final bodies:Array<SimulatedBody>;
}

@:wire struct StepSimulationRequest {
  @:min(1) @:max(100000) public final ticks:Int = 1;
}

/** What can be asked of a simulation that runs without a window and advances only when told to. */
interface SimulationCommandService {
  /** Starts an empty simulation in place of the current one. */
  @:mutating @:name("simulation.create")
  function create(request:CreateSimulationRequest):Result<SimulationState, SimulationCommandError>;

  /** Reports the clock of the simulation and how many bodies it has. */
  @:readOnly @:name("simulation.inspect")
  function inspect():Result<SimulationState, SimulationCommandError>;

  /** Adds a body. */
  @:mutating @:name("simulation.add_body")
  function addBody(request:AddBodyRequest):Result<SimulatedBody, SimulationCommandError>;

  /** Lists the bodies with their poses and velocities now. */
  @:readOnly @:name("simulation.list_bodies")
  function listBodies():Result<SimulatedBodies, SimulationCommandError>;

  /** Reads the pose and velocity of one body now. */
  @:readOnly @:name("simulation.inspect_body")
  function inspectBody(request:BodyRequest):Result<SimulatedBody, SimulationCommandError>;

  /** Advances the simulation by whole ticks, which are its progress. */
  @:mutating @:name("simulation.step")
  function step(request:StepSimulationRequest,
      ?progress:ProgressReporter):Result<SimulationState, SimulationCommandError>;

  /** Returns every body to where it was added, at rest, and the clock to zero. */
  @:mutating @:name("simulation.reset")
  function reset():Result<SimulationState, SimulationCommandError>;
}

/** The simulation commands as a table for a registry of commands called by name. */
function simulationCommands(service:SimulationCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<SimulationCommandService>(service);
