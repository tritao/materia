package materia.process.session;

import materia.process.simulation.SimulatedWelder;
import materia.process.simulation.SimulationWelderSupply;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.model.RobotModel;
import materia.robot.simulation.Simulation;
import materia.robot.world.RobotWorld;
import materia.sim.SimObject;
import materia.sim.runtime.DynamicObstacles;
import materia.sim.runtime.DynamicObstacles.DynamicObstacleSource;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;

/** Wired signals and virtual-device configuration for `RobotSessionBuild`. */
typedef RobotSessionOptions = {
  signals:Null<CellSignals>,
  virtualWelder:Bool,
  virtualNutrunner:Bool,
  welderSupplyFactory:Null<(SimulatedWelder) -> SimulationWelderSupply>
};

/**
 * The robotics side of a `SessionBuild`: the world, the robot simulation and the robots and tools built so
 * far. The builder attaches one to each build, and robotics providers read it back with `of`.
 */
class RobotSessionBuild {
  static final KEY = SessionKey<RobotSessionBuild>("materia.process.session.robots", raw -> raw as? RobotSessionBuild);

  /** The domain-neutral build this extends. */
  public final build:SessionBuild;
  /** The world the session's robots join once it is installed. */
  public final world:RobotWorld;
  /** Run the welders and nutrunners as virtual devices. */
  public final virtualWelder:Bool;
  /** Run nutrunners as virtual devices. */
  public final virtualNutrunner:Bool;
  /** Optional external welder supply factory. */
  public final welderSupplyFactory:Null<(SimulatedWelder) -> SimulationWelderSupply>;
  /** The cell's wired signals, when it has any. */
  public final signals:Null<CellSignals>;
  /** The assembly robot programs without a controller run on, once the controllers are built. */
  public private(set) var assembly:Null<AssemblyRobot> = null;
  public private(set) var assemblyIndex:Int = -1;
  /** Every simulated robot's id and model, in simulation order. */
  public final robotIds:Array<String> = [];
  public final robotModels:Array<RobotModel> = [];
  /** The tools that act on the environment's objects, once the environment is built. */
  public private(set) var tools:Null<SimulatedTools> = null;
  /** Static environment boxes a mobile robot plans around. */
  public private(set) var floorObstacles:Array<MissionPlayer.FloorObstacle> = [];
  final robotsByController = Map<String, AssemblyRobot>();
  final indexByController = Map<String, Int>();
  final allAssemblyRobots:Array<AssemblyRobot> = [];
  final channelsByRobot = Map<String, Array<ProcessChannelDeclaration>>();
  var preferred:Null<String> = null;

  function new(build:SessionBuild, world:RobotWorld, public final simulation:Simulation, options:RobotSessionOptions) {
    this.build = build;
    this.world = world;
    this.signals = options.signals;
    this.virtualWelder = options.virtualWelder;
    this.virtualNutrunner = options.virtualNutrunner;
    this.welderSupplyFactory = options.welderSupplyFactory;
  }

  /** Gives `build` its robotics state. */
  public static function attach(build:SessionBuild, world:RobotWorld, simulation:Simulation,
      options:RobotSessionOptions):RobotSessionBuild {
    final robots = RobotSessionBuild(build, world, simulation, options);
    build.put(KEY, robots);
    final obstacles:DynamicObstacleSource = RobotLinkBounds(robots);
    build.put(DynamicObstacles.KEY, obstacles);
    return robots;
  }

  /** The robotics state of `build`; throws when its builder attached none. */
  @:borrowed public static function of(build:SessionBuild):RobotSessionBuild
    return build.get(KEY) ?? throw Exception("Session build has no robotics state");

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
    this.tools = tools;
    this.floorObstacles = floorObstacles;
    build.environmentReady(objects);
  }
}
