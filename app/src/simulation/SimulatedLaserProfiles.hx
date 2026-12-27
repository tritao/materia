package app.simulation;

import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.ui.EditorScene;
import kinematicskit.KinematicSnapshot;
import kinematicskit.KinematicState;
import materia.project.SceneArtifact.SceneArtifactLaser;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;
import processkit.session.AssemblyRobot;
import processkit.session.MissionLaserHost;
import processkit.session.MissionLaserHost.MissionLaserSubscription;
import processkit.session.SessionCapabilities.SessionOwnerThread;
import processkit.session.SessionMember;
import robotkit.core.RobotSnapshot;
import robotkit.kinematics.RobotKinematics;
import robotkit.simulation.Simulation;
import sensorkit.LaserCalibration;
import sensorkit.LaserDeliveryQueue.LaserDeliverySample;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.render.SceneLaserProfiler;
import sensorkit.render.SceneLaserSource;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

class LaserProfileSubscription implements MissionLaserSubscription implements std.Disposable {
  final source:SimulatedLaserProfiles;
  final id:String;
  var active:Bool = true;

  @:allow(app.simulation.SimulatedLaserProfiles)
  function new(source:SimulatedLaserProfiles, id:String) {
    this.source = source;
    this.id = id;
  }

  public function dispose():Void {
    if (!active) return;
    active = false;
    source.release(id);
  }
}

/** Plant geometry produces measurements; encoder FK/localization supplies their capture context. */
class SimulatedLaserProfiles implements SessionMember implements SessionOwnerThread implements MissionLaserHost {
  public private(set) var failure:Null<String> = null;
  final robot:AssemblyRobot;
  final simulation:Simulation;
  final robotIndex:Int;
  final scene:EditorScene;
  final renderer:SceneRenderer;
  final configurations:Array<SceneArtifactRobotSensor>;
  final poses:() -> Array<SimulationPoseVisual>;
  final rootEstimate:(RobotSnapshot) -> Null<Transform3>;
  final model:kinematicskit.KinematicModel;
  final kinematics:KinematicSnapshot;
  final jointIndices:Array<Int>;
  var sources = new Map<String, SceneLaserSource<Transform3>>();
  var latest = new Map<String, LaserDeliverySample<Transform3>>();
  final subscribers = new Map<String, Int>();

  /** GPU depth capture runs on the session owner's thread. */
  public function needsOwnerThread():Bool return true;

  /** Optical acquisition runs only while a controller or viewer consumes it. */
  public function acquire(id:String):MissionLaserSubscription {
    final source = sources.get(id);
    if (source == null) throw 'Unknown laser source "$id"';
    final count = subscribers.get(id);
    if (count == null || count == 0) {
      source.clear();
      latest.remove(id);
      subscribers.set(id, 1);
    } else {
      subscribers.set(id, count + 1);
    }
    return new LaserProfileSubscription(this, id);
  }

  @:allow(app.simulation.LaserProfileSubscription)
  function release(id:String):Void {
    final count = subscribers.get(id);
    if (count == null || count <= 0) return;
    if (count > 1) {
      subscribers.set(id, count - 1);
      return;
    }
    subscribers.remove(id);
    latest.remove(id);
    final source = sources.get(id);
    source?.clear();
  }

  public function new(robot:AssemblyRobot,
      simulation:Simulation,
      robotIndex:Int,
      scene:EditorScene,
      renderer:SceneRenderer,
      configurations:Array<SceneArtifactRobotSensor>,
      poses:() -> Array<SimulationPoseVisual>,
      rootEstimate:(RobotSnapshot) -> Null<Transform3>) {
    this.robot = robot;
    this.simulation = simulation;
    this.robotIndex = robotIndex;
    this.scene = scene;
    this.renderer = renderer;
    this.configurations = configurations;
    this.poses = poses;
    this.rootEstimate = rootEstimate;
    model = RobotKinematics.compile(robot.model);
    kinematics = new KinematicSnapshot(model);
    jointIndices = [for (dof in 0...model.dofCount()) {
      var id = model.dofId(dof), index = -1;
      for (j in 0...robot.model.joints.length) {
        if (robot.model.joints[j].id == id) index = j;
      }
      if (index < 0) throw 'Laser capture has no encoder for joint "$id"';
      index;
    }];
    reset();
  }

  public function reset():Void {
    sources = new Map();
    latest = new Map();
    failure = null;
    final clock = robot.robot.snapshot().sourceClockId;
    for (configuration in configurations) {
      final c = configuration.laser ?? throw 'Laser source "${configuration.id}" has no calibration';
      final calibration = new LaserCalibration(c.width,
        c.height,
        c.fovY,
        c.nearMeters,
        c.farMeters,
        point(c.sheetNormal),
        c.sheetOffsetMeters,
        point(c.transverseAxis),
        c.maxSurfaceStepMeters);
      sources.set(configuration.id,
        new SceneLaserSource(new SceneLaserProfiler(calibration, 1),
        configuration.id,
        clock,
        configuration.updateRate ?? 0.0,
        c.deliveryLatencySeconds));
    }
  }

  public function beforeReset():Void {
    for (source in sources) source.clear();
    latest = new Map();
  }

  public function present():Void {}

  public function dispose(?releases:Array<() -> Void>):Void {
    beforeReset();
    subscribers.clear();
    renderer.dispose();
  }

  public function feed():Void {
    if (failure != null) return;
    try {
      final snapshot = robot.robot.snapshot();
      final now = Int64.toFloat(snapshot.sourceTimestampNs) * 1e-9;
      final estimate = rootEstimate(snapshot);
      // Homing may not yet have a synchronized localization observation.
      if (estimate == null) return;
      final state = new KinematicState(model, [for (index in jointIndices) snapshot.positions.get(index)]);
      kinematics.evaluate(state);
      final root = kinematics.bodyPose(model.bodyIndex(robot.rootLink));
      var plant:Null<Array<SimulationPoseVisual>> = null;
      for (configuration in configurations) {
        if (!subscribers.exists(configuration.id)) continue;
        final source = sources.get(configuration.id) ?? throw 'Unknown laser source "${configuration.id}"';
        if (source.captureDue(now)) {
          if (plant == null) plant = poses();
          final frame = robot.sensorFrames.get(configuration.id);
          if (frame == null) throw "Laser mount frame is missing";
          final relative = root.inverse().compose(kinematics.framePose(model.frameIndex(frame.id)));
          final context = estimate.compose(relative);
          final linkIndex = robot.model.links.indexOf(frame.link);
          final actual = simulation.linkPose(robotIndex, linkIndex);
          final camera = Transform3.fromArrays(actual.position, actual.rotation)
            .compose(Transform3.fromArrays(frame.position, frame.rotation));
          final cameraWorld = renderTransform(camera);
          // No viewport need be open to have built the threads the laser sees.
          scene.prepareFrame();
          final view = scene.configureRenderView(new SceneView(), source.sensor.viewProjection(cameraWorld), plant);
          source.capture(now, renderer, scene.renderSnapshot(), cameraWorld, view, context);
        }
        for (packet in source.deliver(now)) {
          final previous = latest.get(configuration.id);
          if (previous == null
            || packet.profile.sequence > previous.profile.sequence) {
            latest.set(configuration.id, packet);
          }
        }
      }
    } catch (error:Exception) {
      failure = '$error';
      beforeReset();
      // Every laser stops here, but a mission only finds out when it next asks for a measurement.
      println('materia: laser sensors stopped: $failure');
    }
  }

  /** What laser `id` is doing, for the Sensors panel. */
  public function status(id:String):String {
    if (failure != null) return "Stopped: " + failure;
    if (!sources.exists(id)) return "Not simulated";
    if (!subscribers.exists(id)) return "Idle · measures while a mission step uses it";
    final packet = latest.get(id);
    if (packet == null) return "Waiting for its first profile";
    final profile = packet.profile;
    return 'Profile ${profile.sequence} · ${profile.points.length} points · taken at '
      + '${profile.captureTime.roundTo(2)} s';
  }

  /** A configured source can have no delivered packet during initial acquisition. */
  public function latestObservation(id:String, workFrame:String, mapToWork:Transform3):Null<LaserProfileCapture> {
    if (failure != null) throw 'Laser source failed: $failure';
    final packet = latest.get(id), source = sources.get(id);
    if (source == null) throw 'Unknown laser source "$id"';
    if (packet == null) return null;
    return new LaserProfileCapture(packet.profile,
      source.sensor.profiler.calibration,
      mapToWork.inverse().compose(packet.context),
      workFrame,
      packet.profile.captureTime,
      packet.profile.clock);
  }

  /** Work placement is the registered estimate, never the plant's workpiece pose. */
  public function observation(id:String, workFrame:String, mapToWork:Transform3):LaserProfileCapture {
    final packet = latestObservation(id, workFrame, mapToWork);
    if (packet == null) throw 'Missing laser observation "$id"';
    return packet;
  }

  static function point(values:Array<Float>):LaserPoint return new LaserPoint(values[0], values[1], values[2]);

  static function renderTransform(pose:Transform3):Transform {
    final result = Transform.identity();
    final rot = pose.rotation();
    final pos = pose.translation();
    final axes = [rot.rotate(new Vec3(1, 0, 0)), rot.rotate(new Vec3(0, 1, 0)), rot.rotate(new Vec3(0, 0, 1))];
    for (column in 0...3) {
      final a = axes[column];
      result.set(column * 4, a.x).set(column * 4 + 1, a.y).set(column * 4 + 2, a.z);
    }
    return result.translated(pos.x, pos.y, pos.z);
  }
}
