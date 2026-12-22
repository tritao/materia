package nativekit.sensor;

import NativeKitSensorSim;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import std.Int64;
import std.bytes.Bytes;

/** A camera's pinhole model and noise: pixels with pixel centres at integer coordinates, metres. */
typedef RayCameraSpec = {
  width:Int,
  height:Int,
  fx:Float,
  fy:Float,
  cx:Float,
  cy:Float,
  nearPlane:Float,
  farPlane:Float,
  /** Additive Gaussian image noise in normalized RGB units. */
  ?imageNoise:Float,
  /** Depth error: standard deviation `depthNoiseConstant + depthNoiseQuadratic * z^2` metres. */
  ?depthNoiseConstant:Float,
  ?depthNoiseQuadratic:Float,
  ?depthQuantization:Float,
  ?seed:Int
};

/** One traced frame: RGB8 rows top first, and float32 camera-forward metres (no return reads as the far plane). */
typedef RayCameraFrame = {rgb:Bytes, depth:Bytes};

/**
 * SensorKit's ray-traced RGB and depth camera over a SceneKit snapshot, headless. The pose follows SceneKit's
 * camera convention: local +X forward, +Z up. Call dispose after use.
 */
class RayCamera implements std.Disposable {
  public final spec:RayCameraSpec;
  final owner:Ownednksensor_ray_camera;
  var disposed = false;

  public function new(spec:RayCameraSpec) {
    this.spec = spec;
    var desc = new nksensor_ray_camera_desc();
    desc.set_struct_size(nksensor_ray_camera_desc.byteSize());
    desc.set_width(spec.width);
    desc.set_height(spec.height);
    desc.set_fx(spec.fx);
    desc.set_fy(spec.fy);
    desc.set_cx(spec.cx);
    desc.set_cy(spec.cy);
    desc.set_near_plane(spec.nearPlane);
    desc.set_far_plane(spec.farPlane);
    desc.set_clear_color(3, 1.0);
    desc.set_gain(1.0);
    desc.set_noise_stddev(spec.imageNoise == null ? 0.0 : spec.imageNoise);
    desc.set_depth_stddev_constant(spec.depthNoiseConstant == null ? 0.0 : spec.depthNoiseConstant);
    desc.set_depth_stddev_quadratic(spec.depthNoiseQuadratic == null ? 0.0 : spec.depthNoiseQuadratic);
    desc.set_depth_quantization(spec.depthQuantization == null ? 0.0 : spec.depthQuantization);
    desc.set_seed(Int64.ofInt(spec.seed == null ? 0 : spec.seed));
    var created = NativeKitSensorSim.nksensor_ray_camera_create(desc);
    if (created.status != NksensorResult.Ok)
      throw 'Ray camera creation failed with SensorKit error ${created.status}';
    owner = created.out_camera;
  }

  /**
   * Traces `snapshot` from the camera's world pose (quaternion x, y, z, w), with the node poses and visibility of
   * `view` when it is given; `sequence` seeds the noise.
   */
  public function capture(snapshot:SceneSnapshot, view:Null<SceneView>, position:Array<Float>,
      orientation:Array<Float>, sequence:Int):RayCameraFrame {
    if (disposed) throw "Ray camera has been disposed";
    if (position.length != 3 || orientation.length != 4)
      throw "Ray camera pose needs a position and a quaternion";
    var pose = new nksensor_pose();
    for (axis in 0...3) pose.set_position(axis, position[axis]);
    for (axis in 0...4) pose.set_orientation(axis, orientation[axis]);
    var pixels = spec.width * spec.height;
    var rgb = Bytes.alloc(pixels * 3);
    var depth = Bytes.alloc(pixels * 4);
    var result = NativeKitSensorSim.nksensor_ray_camera_capture(owner.borrow(),
      snapshot.nativeHandle(),
      view == null ? null : @:privateAccess view.nativeValue(),
      pose,
      Int64.ofInt(sequence),
      rgb,
      Int64.ofInt(rgb.length),
      depth,
      Int64.ofInt(depth.length));
    if (result != NksensorResult.Ok) throw 'Ray camera capture failed with SensorKit error $result';
    return {rgb: rgb, depth: depth};
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }
}
