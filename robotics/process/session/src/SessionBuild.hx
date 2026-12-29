package materia.process.session;

import materia.process.session.SessionClaim.SessionClaimConflict;
import materia.process.session.SessionClaim.SessionClaimKind;
import materia.process.session.SessionClaim.SessionClaims;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.model.RobotModel;
import materia.robot.simulation.Simulation;
import materia.robot.world.RobotWorld;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;

/** A member a provider added to a session, under the provider's id and its kind's place in `SessionOrder`. */
class SessionEntry {

  public function new(public final id:String, public final member:SessionMember, public final order:Int) {}
}

/** Runtime geometry, wired signals and virtual-device configuration for `SessionBuild`. */
typedef SessionBuildOptions = {
  geometry:SessionRuntimeGeometry,
  signals:Null<CellSignals>,
  virtualWelder:Bool,
  virtualNutrunner:Bool,
  welderSupplyFactory:Null<(materia.process
    .simulation.SimulatedWelder) -> materia.process.simulation.SimulationWelderSupply>
};

/**
 * One session being built: what providers read (the project, the simulation and the robots built so far)
 * and where they put what they build. The session's builder fills it in phase by phase; nothing in it is
 * live until the builder installs the finished session.
 */
class SessionBuild {
  /** The project the session simulates, or null for a scene without one. */
  public final context:Null<SessionBuildContext>;
  /** The world the session's robots join once it is installed. */
  public final world:RobotWorld;
  /** The scene geometry members present on. */
  public final geometry:SessionRuntimeGeometry;
  /** Run the welders and nutrunners as virtual devices. */
  public final virtualWelder:Bool;
  /** Run nutrunners as virtual devices. */
  public final virtualNutrunner:Bool;
  /** Optional external welder supply factory. */
  public final welderSupplyFactory:Null<(materia.process
    .simulation.SimulatedWelder) -> materia.process.simulation.SimulationWelderSupply>;
  /** The cell's wired signals, when it has any. */
  public final signals:Null<CellSignals>;
  /** The assembly robot programs without a controller run on, once the controllers are built. */
  public private(set) var assembly:Null<AssemblyRobot> = null;
  public private(set) var assemblyIndex:Int = -1;
  /** Every simulated robot's id and model, in simulation order. */
  public final robotIds:Array<String> = [];
  public final robotModels:Array<RobotModel> = [];
  /** The environment's objects and the tools that act on them, once the environment is built. */
  public private(set) var tools:Null<SimulatedTools> = null;
  public private(set) var objects:Array<{id:String, object:SimObject}> = [];
  /** Static environment boxes a mobile robot plans around. */
  public private(set) var floorObstacles:Array<MissionPlayer.FloorObstacle> = [];
  /** Warnings for the user about what was built. */
  public final warnings:Array<String> = [];
  final robotsByController = Map<String, AssemblyRobot>();
  final indexByController = Map<String, Int>();
  final allAssemblyRobots:Array<AssemblyRobot> = [];
  final entries:Array<SessionEntry> = [];
  final claims:Array<{owner:String, kind:SessionClaimKind}> = [];
  final channelsByRobot = Map<String, Array<ProcessChannelDeclaration>>();
  final values = Map<String, Any>();
  var preferred:Null<String> = null;

  public function new(context:Null<SessionBuildContext>,
      world:RobotWorld,
      public final simulation:Simulation,
      public final session:SimSession,
      public final timestep:Float,
      options:SessionBuildOptions) {
    this.context = context;
    this.world = world;
    this.geometry = options.geometry;
    this.signals = options.signals;
    this.virtualWelder = options.virtualWelder;
    this.virtualNutrunner = options.virtualNutrunner;
    this.welderSupplyFactory = options.welderSupplyFactory;
  }

  /** Adds `member` under provider `id`, fed and retired as `order` (a `SessionOrder` kind) says. */
  public function add(id:String, member:SessionMember,
      order:Int):Void entries.push(SessionEntry(id, member, order));

  /** The members provider `id` added so far. */
  public function membersOf(id:String):Array<SessionMember> return [for (entry in entries) if (entry.id == id)
    entry.member];

  /** Every member added so far, in feed order; members of one kind keep the order they were added in. */
  public function members():Array<SessionEntry> {
    final indexed = [for (i in 0...entries.length) {entry: entries[i], index: i}];
    indexed.sort((a, b) -> {
      final d = a.entry.order - b.entry.order;
      return d != 0 ? d : a.index - b.index;
    });
    return [for (item in indexed) item.entry];
  }

  /** Claims that `kind` runs on `owner` (a robot id, or `SessionClaims.CELL`); throws the conflict with an earlier claim. */
  public function claim(owner:String, kind:SessionClaimKind):Void {
    for (held in claims) {
      if (held.owner == owner
        && SessionClaims.conflicts(owner, held.kind, kind)) {
        throw SessionClaimConflict(owner, held.kind, kind);
      }
    }
    claims.push({owner: owner, kind: kind});
  }

  /** Whether `kind` was claimed on `owner`. */
  public function claimed(owner:String, kind:SessionClaimKind):Bool {
    for (held in claims) {
      if (held.owner == owner && held.kind == kind) return true;
    }
    return false;
  }

  /** Declares process channels the controller's robot must expose. */
  public function declareChannels(controller:SessionController, declarations:Array<ProcessChannelDeclaration>):Void {
    final declared = channelsByRobot.get(controller.robotId);
    if (declared == null) channelsByRobot.set(controller.robotId, declarations.copy());
    else for (declaration in declarations) declared.push(declaration);
  }

  /** The process channels declared for the controller's robot, or null for none. */
  public function channelsFor(controller:SessionController):Null<Array<ProcessChannelDeclaration>> return channelsByRobot.get(controller.robotId);

  /** Asks that this controller's robot be the session's assembly robot (the robot of the first program). */
  public function preferAssembly(controller:SessionController):Void preferred = controller.robotId;

  /** The builder records a built controller's robot. */
  public function controllerReady(controller:SessionController, robot:AssemblyRobot):Void {
    addAssemblyRobot(robot);
    final id = controller.id();
    if (id != null) {
      robotsByController.set(id, robot);
      indexByController.set(id, controller.robotIndex);
    }
    if (assembly == null || id == null || preferred == controller.robotId) {
      assembly = robot;
      assemblyIndex = controller.robotIndex;
    }
  }

  /** Records an assembly robot (controller-owned or independent mounted tool runtime). */
  public function addAssemblyRobot(robot:AssemblyRobot):Void {
    if (!allAssemblyRobots.contains(robot)) allAssemblyRobots.push(robot);
  }

  /** Every built assembly robot in simulation order, including independent mounted tool runtimes. */
  public function assemblyRobots():Array<AssemblyRobot> return allAssemblyRobots.copy();

  /** The robot of controller `id`, or null. */
  public function robotOf(id:String):Null<AssemblyRobot> return robotsByController.get(id);

  /** The simulation index of controller `id`'s robot, or null. */
  public function indexOf(id:String):Null<Int> return indexByController.get(id);

  /** Every authored controller's robot. */
  public function controllerRobots():Array<AssemblyRobot> return [for (id in robotsByController.keys())
    robotsByController.get(id)];

  /** The builder records the built environment. */
  public function environmentReady(objects:Array<{id:String, object:SimObject}>, tools:SimulatedTools,
      floorObstacles:Array<MissionPlayer.FloorObstacle>):Void {
    this.objects = objects;
    this.tools = tools;
    this.floorObstacles = floorObstacles;
  }

  /** Shares `value` under `key` with later providers. */
  public function put<T>(key:SessionKey<T>, escaping value:T):Void values.set(key.name, key.encode(value));

  /** The value shared under `key`, or null. */
  @:borrowed public function get<T>(key:SessionKey<T>):Null<T> {
    final raw = values.get(key.name);
    return raw == null ? null : key.decode(raw);
  }
}
