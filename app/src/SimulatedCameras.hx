package app;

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
class SimulatedCameras implements SimulationStepObserver {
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
      var model = sensor.camera;
      if (model == null) continue;
      for (index in 0...blueprints.length) {
        var colour = [
          for (item in blueprints[index].externalSensorLayout()) if (item.id == sensor.id + "/" + COLOR) item
        ];
        if (colour.length != 1) continue;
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

  /** The camera's optical frame in the world now: SceneKit's camera convention, +X forward, +Z up. */
  public function pose(id:String):Transform3 {
    var camera = find(id);
    var link = simulation.linkPose(camera.robotIndex, camera.mount.link);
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
    var camera = find(id);
    var at = pose(id);
    var view = new SceneView();
    scene.configureSensorView(view, application.livePoses());
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CAMERA_DUMP") #end) != null) {
      var forward = new Quat(at.qx, at.qy, at.qz, at.qw).rotate(new Vec3(1, 0, 0));
      println('camera exposure ${camera.sequence}: pose=${[at.x, at.y, at.z, at.qx, at.qy, at.qz, at.qw]}, '
        + 'centre=${scene.pickRayWithView(view, at.x, at.y, at.z, forward.x, forward.y, forward.z)}');
    }
    camera.sequence = Int64.add(camera.sequence, Int64.ofInt(1));
    var frame = camera.camera.capture(scene.renderSnapshot(),
      view,
      [at.x, at.y, at.z],
      [at.qx, at.qy, at.qz, at.qw],
      Int64.toInt(camera.sequence));
    var now = simulation.sourceTimestampNs();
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
    var now = Int64.toFloat(sourceTimestampNs) * 1e-9;
    var index = 0;
    while (index < pending.length) {
      var frame = pending[index];
      if (frame.due > now + 1e-9) {
        index++;
        continue;
      }
      pending.splice(index, 1);
      var camera = frame.camera, model = camera.camera.spec, runtime = camera.runtime;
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
    }
  }

  /** Frames not yet delivered are lost with a reset, as a camera's are when its host restarts. */
  public function reset():Void pending.truncate(0);

  public function dispose():Void {
    pending.truncate(0);
    for (camera in cameras) camera.camera.dispose();
    cameras.truncate(0);
  }

  function find(id:String):CellCamera {
    for (camera in cameras) if (camera.id == id) return camera;
    throw 'No simulated camera "$id"';
  }
}
