package app.simulation;

import app.ui.EditorScene;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import nativekit.scene.SceneView;
import nativekit.sensor.RayCamera;
import processkit.session.MissionPerception;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeSensorBlueprint;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationStepObserver;
import robotkit.streams.CameraImage;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import std.bytes.Bytes;

/** One depth camera on a robot: its two streams' sensors, where it is mounted and its ray-traced model. */
private class CellCamera {
  public final id:String;
  public final robotIndex:Int;
  public final runtime:RobotRuntime;
  public final mount:RobotRuntimeSensorBlueprint;
  public final camera:RayCamera;
  public var sequence:Int64 = Int64.ofInt(0);
  /** Exposure time of the last image delivered to the robot, seconds; null before the first. */
  public var deliveredAt:Null<Float> = null;
  /** Why the last trigger gave no image, or null. */
  public var failure:Null<String> = null;

  public function new(id:String,
      robotIndex:Int,
      runtime:RobotRuntime,
      mount:RobotRuntimeSensorBlueprint,
      camera:RayCamera) {
    this.id = id;
    this.robotIndex = robotIndex;
    this.runtime = runtime;
    this.mount = mount;
    this.camera = camera;
  }
}

/** A captured frame waiting out the camera's exposure and transfer before it reaches its robot. */
private typedef PendingFrame = {
  camera:CellCamera,
  sequence:Int64,
  due:Float,
  capturedNs:Int64,
  rgb:Bytes,
  depth:Bytes
};

/**
 * The simulated cell cameras: each depth camera's colour and depth streams, as robot camera sensors. Machine-vision
 * cameras here run on a software trigger: `trigger` exposes a frame of the scene as it is drawn now, ray-traced by
 * SensorKit at the camera's live pose, and the frame reaches the robot's sensor streams after `LATENCY_SECONDS`,
 * stamped with its exposure time.
 */
class SimulatedCameras implements SimulationStepObserver implements std.Disposable {
  /** A depth camera's colour stream, `rgb8`. */
  public static inline final COLOR = MissionPerception.COLOR;
  /** A depth camera's depth stream, `depth32f` camera-forward metres. */
  public static inline final DEPTH = MissionPerception.DEPTH;
  /** Assumed exposure and USB transfer of one colour and depth frame pair, seconds. */
  public static inline final LATENCY_SECONDS:Float = 0.05;

  var application:ApplicationSimulation;
  var scene:EditorScene;
  final simulation:Simulation;
  final cameras:Array<CellCamera> = [];
  final pending:Array<PendingFrame> = [];
  /** Declared cameras that no robot has a colour stream for, so nothing can trigger them. */
  final unattached:Array<String> = [];

  public function new(application:ApplicationSimulation,
      scene:EditorScene,
      simulation:Simulation,
      runtimes:Array<RobotRuntime>,
      blueprints:Array<RobotRuntimeBlueprint>,
      declared:Array<SceneArtifactRobotSensor>) {
    this.application = application;
    this.scene = scene;
    this.simulation = simulation;
    for (sensor in declared) {
      final model = sensor.camera;
      if (model == null) continue;
      var attached = false;
      for (index in 0...blueprints.length) {
        final colour = [
          for (item in blueprints[index].externalSensorLayout()) if (item.id == sensor.id + "/" + COLOR) item
        ];
        if (colour.length != 1) continue;
        attached = true;
        cameras.push(new CellCamera(sensor.id, index, runtimes[index], colour[0], new RayCamera({
          width: model.width,
          height: model.height,
          fx: model.fx,
          fy: model.fy,
          cx: model.cx,
          cy: model.cy,
          nearPlane: model.nearPlane,
          farPlane: model.farPlane,
          imageNoise: model.imageNoise,
          depthNoiseConstant: model.depthNoiseConstant,
          depthNoiseQuadratic: model.depthNoiseQuadratic,
          depthQuantization: model.depthQuantization
        })));
      }
      if (!attached) {
        unattached.push(sensor.id);
        println('materia: camera "${sensor.id}" gives no images: no simulated robot has its colour stream');
      }
    }
  }

  /** Whether any robot carries a simulated camera. */
  public function empty():Bool return cameras.length == 0;

  /** Prepared cameras move with their native world, but expose the receiving editor's live scene. */
  public function install(application:ApplicationSimulation, scene:EditorScene):Void {
    this.application = application;
    this.scene = scene;
  }

  public function ids():Array<String> return [for (camera in cameras) camera.id];

  /** Why cameras give no images, one line for each that failed or that no robot carries. */
  public function problems():Array<String> {
    final result = [for (id in unattached) 'Camera "$id" gives no images: no simulated robot has its colour stream'];
    for (camera in cameras) {
      if (camera.failure != null)
        result.push('Camera "${camera.id}" gave no image: ${camera.failure}');
    }
    return result;
  }

  /** What camera `id` is doing, for the Sensors panel. */
  public function status(id:String):String {
    if (unattached.contains(id)) return "Not simulated";
    for (camera in cameras) {
      if (camera.id == id) {
        if (camera.failure != null) return "Failed: " + camera.failure;
        for (frame in pending) {
          if (frame.camera == camera) return "Taking an image";
        }
        final at = camera.deliveredAt;
        if (at == null) return "Idle · takes an image when a mission triggers it";
        final model = camera.camera.spec;
        return 'Image ${camera.sequence} · ${model.width} × ${model.height} px · taken at ${at.roundTo(2)} s';
      }
    }
    return "Not simulated";
  }

  /** The camera's optical frame in the world now: SceneKit's camera convention, +X forward, +Z up. */
  public function pose(id:String):Transform3 {
    final camera = find(id);
    final link = simulation.linkPose(camera.robotIndex, camera.mount.link);
    return new Transform3(link.position[0],
      link.position[1],
      link.position[2],
      link.rotation[0],
      link.rotation[1],
      link.rotation[2],
      link.rotation[3]).compose(new Transform3(camera.mount.position.get(0),
      camera.mount.position.get(1),
      camera.mount.position.get(2),
      camera.mount.rotation.get(0),
      camera.mount.rotation.get(1),
      camera.mount.rotation.get(2),
      camera.mount.rotation.get(3)));
  }

  /** Exposes one frame of camera `id` now; it is delivered to the robot's streams after the camera's latency. */
  public function trigger(id:String):Void {
    final camera = find(id);
    try expose(camera) catch (error:Exception) {
      camera.failure = '$error';
      println('materia: camera "$id" gave no image: $error');
      throw error;
    }
    camera.failure = null;
  }

  function expose(camera:CellCamera):Void {
    final id = camera.id;
    final at = pose(id);
    final view = new SceneView();
    scene.configureSensorView(view, application.livePoses());
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CAMERA_DUMP") #end) != null) {
      final forward = new Quat(at.qx, at.qy, at.qz, at.qw).rotate(new Vec3(1, 0, 0));
      println('camera exposure ${camera.sequence}: pose=${[at.x, at.y, at.z, at.qx, at.qy, at.qz, at.qw]}, '
        + 'centre=${scene.pickRayWithView(view, at.x, at.y, at.z, forward.x, forward.y, forward.z)}');
    }
    camera.sequence = Int64.add(camera.sequence, Int64.ofInt(1));
    final frame = camera.camera.capture(scene.renderSnapshot(),
      view,
      [at.x, at.y, at.z],
      [at.qx, at.qy, at.qz, at.qw],
      Int64.toInt(camera.sequence));
    final now = simulation.sourceTimestampNs();
    pending.push({
      camera: camera,
      sequence: camera.sequence,
      due: Int64.toFloat(now) * 1e-9 + LATENCY_SECONDS,
      capturedNs: now,
      rgb: frame.rgb,
      depth: frame.depth
    });
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    final now = Int64.toFloat(sourceTimestampNs) * 1e-9;
    var index = 0;
    while (index < pending.length) {
      final frame = pending[index];
      if (frame.due > now + 1e-9) {
        index++;
        continue;
      }
      pending.splice(index, 1);
      final camera = frame.camera, model = camera.camera.spec, runtime = camera.runtime;
      runtime.publishSensorFrame(camera.id + "/" + COLOR,
        [],
        frame.sequence,
        frame.capturedNs,
        runtime.sourceClockId,
        new CameraImage(model.width, model.height, "rgb8", frame.rgb));
      runtime.publishSensorFrame(camera.id + "/" + DEPTH,
        [],
        frame.sequence,
        frame.capturedNs,
        runtime.sourceClockId,
        new CameraImage(model.width, model.height, "depth32f", frame.depth));
      camera.deliveredAt = Int64.toFloat(frame.capturedNs) * 1e-9;
    }
  }

  /** Frames not yet delivered are lost with a reset, as a camera's are when its host restarts. */
  public function reset():Void {
    pending.truncate(0);
    for (camera in cameras) {
      camera.deliveredAt = null;
      camera.failure = null;
    }
  }

  public function dispose():Void {
    pending.truncate(0);
    for (camera in cameras) camera.camera.dispose();
    cameras.truncate(0);
  }

  function find(id:String):CellCamera {
    for (camera in cameras) {
      if (camera.id == id) return camera;
    }
    throw 'No simulated camera "$id"';
  }
}
