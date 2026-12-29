package materia.robot.worldd;

import materia.robot.deployment.PerceptionPipelineConfig;
import materia.robot.deployment.SerialDeployment;
import materia.robot.model.RobotModel;
import materia.robot.perception.PerceptionHost;
import materia.robot.perception.PerceptionPipelineRegistry;
import materia.robot.remote.RemoteRobot;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.world.RobotWorld;
import std.Int64;

/** Headless composition of the existing RobotWorld and a shared Simulation
 * this host owns end to end (through a SimulationHarness). */
class WorldHost implements std.Disposable {
  public final world:RobotWorld;
  public final simulation:SimulationHarness;
  var closed:Bool = false;
  final perceptionHosts:Map<String, PerceptionHost> = Map<String, PerceptionHost>();
  /** The remote robots among those `world` holds and closes. */
  @:borrowed final remoteRobots:Map<String, RemoteRobot> = Map<String, RemoteRobot>();
  final perceptionSequences:Map<String, Int64> = Map<String, Int64>();

  public function new(fixedTimestep:Float = 0.01, physicsSubsteps:Int = 1) {
    world = RobotWorld();
    simulation = SimulationHarness(fixedTimestep, physicsSubsteps);
  }

  public function addSimulatedRobot(id:String, model:RobotModel):SimulatedRobot {
    ensureOpen();
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final runtime = simulation.simulation.addRobot(blueprint);
    final robot = SimulatedRobot(id,
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    world.attach(robot);
    return robot;
  }

  public function addRemoteRobot(id:String,
      camera:Bool = false,
      ?deployment:SerialDeployment,
      ?credentials:materia.robot.auth.ClientCredentials):RemoteRobot {
    ensureOpen();
    final robot = RemoteRobot(id, credentials);
    if (camera) robot.enableCamera();
    world.attach(robot);
    remoteRobots.set(id, robot);
    if (deployment != null) configurePerception(robot, deployment.perception);
    return robot;
  }

  /** Enables pipelines placed at worldd and requests their remote camera inputs. */
  public function configurePerception(robot:RemoteRobot, configs:Array<PerceptionPipelineConfig>):Void {
    ensureOpen();
    if (remoteRobots.get(robot.id()) != robot) throw "WorldHost does not own this remote robot";
    materia.robot.inference.ObjectDetectorPipeline.install();
    final pipelines:Array<materia.robot.perception.PerceptionPipeline> = [];
    for (config in configs) {
      if (config.host == "worldd") {
        robot.enableCamera();
        pipelines.push(PerceptionPipelineRegistry.create(config, "worldd/" + config.id));
      }
    }
    final previous = perceptionHosts.get(robot.id());
    previous?.dispose();
    if (pipelines.length > 0) perceptionHosts.set(robot.id(), PerceptionHost(pipelines));
    else perceptionHosts.remove(robot.id());
  }

  /** Runs one shared deterministic tick and returns the immutable world view. */
  public function step(timestampNs:Int64):materia.robot.world.WorldSnapshot {
    ensureOpen();
    simulation.step(timestampNs);
    final stalePerception = [for (id in perceptionHosts.keys()) if (world.robot(id) != remoteRobots.get(id)) id];
    for (id in stalePerception) {
      final host = perceptionHosts.get(id);
      host?.dispose();
      perceptionHosts.remove(id);
      remoteRobots.remove(id);
    }
    for (id in world.robotIds()) {
      final host = perceptionHosts.get(id);
      if (host == null) continue;
      final robot = remoteRobots.get(id);
      if (robot == null) continue;
      for (sensor in robot.streams().latestFrames()) {
        if (sensor.image != null) {
          final key = id + ":" + sensor.sensorId;
          final last = perceptionSequences.get(key);
          // A remote camera may restart its sequence after the device reconnects.
          if (last == null || Int64.compare(sensor.sequence, last) != 0) {
            perceptionSequences.set(key, sensor.sequence);
            host.submit(sensor);
          }
        }
      }
      for (observation in host.poll()) {
        robot.publishObservation(observation);
      }
    }
    return world.snapshot();
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    for (host in perceptionHosts) host.dispose();
    world.close();
    simulation.dispose();
  }

  public function dispose():Void {
    close();
  }

  function ensureOpen():Void if (closed) throw "WorldHost has been closed";
}
