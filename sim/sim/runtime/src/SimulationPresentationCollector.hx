package materia.sim.runtime;

import materia.machine.process.BeltVisuals;
import materia.machine.process.CableChainVisuals;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionCapabilities.SessionPhysicsPresentation;
import materia.process.session.SessionMember;
import materia.robot.core.Robot;
import materia.robot.core.SensorFrame;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationPresentationSnapshot;
import materia.robot.simulation.SimulationSpace;
import materia.robot.world.RobotWorld;
import materia.sim.SimFrame;
import materia.sim.SimObject;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.RuntimePresentationSnapshot.GeometryOverlay;
import materia.sim.runtime.RuntimePresentationSnapshot.PresentationSnapshotOptions;
import materia.sim.runtime.RuntimePresentationSnapshot.RuntimePhysicsFrame;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import materia.sim.runtime.SimulationDomainContributor.GeometryPresentation;
import materia.sim.runtime.SimulationDomainContributor.MaterialPresentation;
import materia.sim.runtime.SimulationEnvironmentBuilder.AssemblyVisual;

/** Live simulation state sampled when assembling a single UI presentation snapshot. */
internal typedef PresentationCaptureInput = {
  var members:Array<SessionMember>;
  var world:RobotWorld;
  var space:Null<SimulationSpace>;
  var simulation:Null<Simulation>;
  var simulatedIds:Array<String>;
  var simulatedLinks:Array<Array<String>>;
  var ownedRobots:Array<Robot>;
  var simulatedObjects:Array<{id:String, object:SimObject}>;
  var assemblyParts:Array<AssemblyVisual>;
  var beltVisuals:Array<BeltVisuals>;
  var cableChainVisuals:Array<CableChainVisuals>;
  var playbackActive:Bool;
  var presentAssemblyPhysics:Bool;
  var backend:Int;
  var fidelity:SimulationFidelity;
  var presentationEpoch:Int;
  /** Constructs the host's snapshot from the captured physics, robots, environment and fidelity. */
  var createSnapshot:(Null<RuntimePhysicsFrame>, Array<SimulationRobotVisual>, Array<SimulationPoseVisual>,
    SimulationFidelity, PresentationSnapshotOptions) -> RuntimePresentationSnapshot;
}

/**
 * Samples physics poses, robot links, sensor frames, assembly part transforms, belt/cable-chain visuals,
 * and geometry overlays into `RuntimePresentationSnapshot` values.
 */
internal class SimulationPresentationCollector {
  /** Captures one coherent physics and sensor presentation frame on the simulation owner thread. */
  public static function capture(input:PresentationCaptureInput):RuntimePresentationSnapshot {
    final active = input.space;
    final robotsInSession = input.simulation;
    final materials = [for (member in input.members) if (member is MaterialPresentation) member];
    // Preview snapshots may publish the last buffered material slabs. Match
    // their geometry/mass before capturing any of the bodies they split.
    if (active != null) {
      for (material in materials) material.prepareMaterialPreview();
    }
    final frame = active?.session?.capture();
    final physics = frame == null || robotsInSession == null ? null : robotsInSession.presentFrame(frame);
    try {
      for (visual in input.beltVisuals) visual.present(physics);
      for (visual in input.cableChainVisuals) visual.present(physics);
      if (physics != null && frame != null) {
        for (material in materials) material.preparePresentation(physics, frame);
      }
    } catch (error:Exception) {
      physics?.dispose();
      frame?.dispose();
      throw error;
    }
    var robotSensorFrames:Array<Null<Array<SensorFrame>>>;
    try {
      robotSensorFrames = sampleRobotSensorFrames(input);
    } catch (error:Exception) {
      physics?.dispose();
      frame?.dispose();
      throw error;
    }
    final robots = buildRobotVisuals(input.simulatedIds, input.simulatedLinks, robotSensorFrames, physics);
    final geometry = [for (member in input.members) if (member is GeometryPresentation) member];
    var orderedEnvironment:Array<SimulationPoseVisual>;
    try {
      orderedEnvironment = buildEnvironmentVisuals(input, frame, geometry, robots);
    } catch (error:Exception) {
      physics?.dispose();
      throw error;
    }
    var overlays:Array<GeometryOverlay>;
    try {
      overlays = [for (stock in geometry) stock.capturePresentation()];
    } catch (error:Exception) {
      physics?.dispose();
      throw error;
    }
    final actualFidelity = resolveFidelity(active, input.backend, input.fidelity);
    return input.createSnapshot(physics == null ? null : RuntimePhysicsFrame(physics),
      robots,
      orderedEnvironment,
      actualFidelity,
      {presentationEpoch: input.presentationEpoch, overlays: overlays});
  }

  /**
   * The scene objects' and assembly parts' live poses, as a presentation draws them, read from the physics now
   * without pumping the robots' streams: safe from inside a tick, as a camera exposing a frame needs.
   */
  public static function captureLivePoses(space:Null<SimulationSpace>, simulation:Null<Simulation>,
      simulatedObjects:Array<{id:String, object:SimObject}>,
      assemblyParts:Array<AssemblyVisual>):Array<SimulationPoseVisual> {
    final result:Array<SimulationPoseVisual> = [];
    if (space == null || simulation == null) return result;
    final frame = space.session.capture();
    {
      defer frame.dispose();
      for (object in simulatedObjects) {
        final pose = frame.objectPose(object.object);
        result.push({
          id: object.id,
          position: [pose.x, pose.y, pose.z],
          rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
        });
      }
    }
    // A sensor sees the physics whether or not a presentation is showing it.
    for (part in assemblyParts) {
      final link = simulation.linkPose(part.robotIndex, part.linkIndex);
      final pose = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
      result.push({id: part.id, position: pose.position, rotation: pose.rotation});
    }
    return result;
  }

  /** Reads assembly part and object transforms directly from `plant` for in-tick sensor capture. */
  public static function capturePlantPoses(plant:Simulation, assemblyParts:Array<AssemblyVisual>,
      objects:Array<{id:String, object:SimObject}>):Array<SimulationPoseVisual> {
    final result:Array<SimulationPoseVisual> = [];
    for (part in assemblyParts) {
      final link = plant.linkPose(part.robotIndex, part.linkIndex);
      final placed = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
      result.push({id: part.id, position: placed.position, rotation: placed.rotation});
    }
    for (entry in objects) {
      final placed = plant.objectPose(entry.object);
      result.push({
        id: entry.id,
        position: [placed.x, placed.y, placed.z],
        rotation: [placed.qx, placed.qy, placed.qz, placed.qw]
      });
    }
    return result;
  }

  /** Publishes every member's current state to the scene, once per presented frame. */
  public static function presentMembers(members:Array<SessionMember>, presentAssemblyPhysics:Bool,
      ?frame:RuntimePresentationSnapshot):Void {
    for (member in members) {
      if (frame != null && (member is GeometryPresentation)) {
        final snapshots = [for (overlay in frame.overlays) if (overlay.id == member.geometryId) overlay];
        if (snapshots.length != 1) throw "Playback frame lost its geometry presentation";
        member.presentSnapshot(snapshots[0]);
      } else if ((member is SessionPhysicsPresentation)) {
        member.presentPhysics(presentAssemblyPhysics);
      } else {
        member.present();
      }
    }
  }

  static function sampleRobotSensorFrames(input:PresentationCaptureInput):Array<Null<Array<SensorFrame>>> {
    final robotSensorFrames:Array<Null<Array<SensorFrame>>> = [];
    for (_ in 0...input.simulatedIds.length) robotSensorFrames.push(null);
    // Poll every attached robot as before, but avoid constructing a WorldSnapshot that this
    // presentation never reads. Streams already observe the runtime snapshot and return the
    // immutable frames needed by the viewport.
    if (!input.playbackActive) input.world.pump();
    final observedRobots = input.playbackActive ? input.ownedRobots : input.world.robots();
    for (robot in observedRobots) {
      final id = robot.id();
      final frames = robot.streams().latestFrames();
      final index = input.simulatedIds.indexOf(id);
      if (index >= 0) robotSensorFrames[index] = frames;
    }
    if (!input.playbackActive) input.world.pump();
    return robotSensorFrames;
  }

  static function buildRobotVisuals(simulatedIds:Array<String>, simulatedLinks:Array<Array<String>>,
      robotSensorFrames:Array<Null<Array<SensorFrame>>>,
      physics:Null<SimulationPresentationSnapshot>):Array<SimulationRobotVisual> {
    final robots:Array<SimulationRobotVisual> = [];
    for (index in 0...simulatedIds.length) {
      final id = simulatedIds[index];
      final sensorFrames = robotSensorFrames[index];
      robots.push({
        id: id,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0],
        sensors: sensorFrames ?? [],
        links: [
          for (linkId in simulatedLinks[index]) {
            id: linkId,
            position: [0.0, 0.0, 0.0],
            rotation: [0.0, 0.0, 0.0, 1.0]
          }
        ]
      });
    }
    if (physics != null) {
      for (pose in physics.poses) {
        switch pose.kind {
          case SimulationPresentationSnapshot.ROBOT_BASE:
            if (pose.robotIndex < robots.length) {
              final current = robots[pose.robotIndex];
              robots[pose.robotIndex] = {
                id: current.id,
                position: pose.position,
                rotation: pose.rotation,
                sensors: current.sensors,
                links: current.links
              };
            }
          case SimulationPresentationSnapshot.ROBOT_LINK:
            if (pose.robotIndex < robots.length && pose.linkIndex < robots[pose.robotIndex].links.length) {
              final link = robots[pose.robotIndex].links[pose.linkIndex];
              robots[pose.robotIndex].links[pose.linkIndex] = {
                id: link.id,
                position: pose.position,
                rotation: pose.rotation
              };
            }
          default:
        }
      }
    }
    return robots;
  }

  static function buildEnvironmentVisuals(input:PresentationCaptureInput, frame:Null<SimFrame>,
      geometry:Array<GeometryPresentation>, robots:Array<SimulationRobotVisual>):Array<SimulationPoseVisual> {
    final orderedEnvironment:Array<SimulationPoseVisual> = [];
    if (frame != null) {
      defer frame.dispose();
      for (object in input.simulatedObjects) {
        final pose = frame.objectPose(object.object);
        final stocks = [for (stock in geometry) if (stock.geometryId == object.id) stock];
        final visual = stocks.length == 1 ? stocks[0].visualPose(pose) : {
          position: [pose.x, pose.y, pose.z],
          rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
        };
        orderedEnvironment.push({
          id: object.id,
          position: visual.position,
          rotation: visual.rotation
        });
      }
    }
    if (input.presentAssemblyPhysics) {
      for (part in input.assemblyParts) {
        // The fixed geometry-centred frame is already expressed on the body's link.
        final link = robots[part.robotIndex].links[part.linkIndex];
        final pose = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
        orderedEnvironment.push({id: part.id, position: pose.position, rotation: pose.rotation});
      }
    }
    return orderedEnvironment;
  }

  static function resolveFidelity(active:Null<SimulationSpace>, backend:Int,
      fidelity:SimulationFidelity):SimulationFidelity {
    if (active != null) return active.session.fidelity;
    return backend == SimulationRuntime.DETERMINISTIC ? SimulationFidelity.Test : fidelity;
  }
}
