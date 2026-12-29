package materia.sensor.render;

import materia.scene.SceneRenderer;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.sensor.laser.DepthLaserProfiler;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserProfile;

/** Frame and timing metadata attached to a captured laser profile. */
typedef LaserCaptureStamp = {
  frame:String,
  sequence:Int,
  captureTime:Float,
  deliveryTime:Float,
  clock:String
}

/** Calibrated laser capture from the actual rendered scene, independent of CAD seam data. */
class SceneLaserProfiler {
  public final profiler:DepthLaserProfiler;

  public function new(calibration:LaserCalibration, public final sceneUnitsPerMeter:Float) {
    if (!Math.isFinite(sceneUnitsPerMeter) || sceneUnitsPerMeter <= 0) throw "Invalid sensor scene unit conversion";
    profiler = DepthLaserProfiler(calibration);
  }

  /** Camera pose belongs to the capture instant, not the later delivery instant.
   * A supplied view carries the host's capture-time plant poses. Its camera
   * projection is replaced by this sensor's calibration before rendering. */
  public function capture(renderer:SceneRenderer, snapshot:SceneSnapshot, cameraWorld:Transform,
      stamp:LaserCaptureStamp, ?captureView:SceneView):LaserProfile {
    final c = profiler.calibration;
    final view = captureView ?? SceneView();
    view.setViewProjection(viewProjection(cameraWorld));
    final depth = renderer.captureDepth(snapshot, view, c.width, c.height);
    return profiler.observe(depth, stamp.frame, stamp.sequence, stamp.captureTime, stamp.deliveryTime, stamp.clock);
  }

  /** SceneKit camera axes are +X forward, +Z up; screen right is -Y. */
  public function viewProjection(cameraWorld:Transform):Transform {
    for (index in 0...16) {
      if (!Math.isFinite(cameraWorld.element(index))) throw "Invalid camera pose";
    }
    for (column in 0...3) {
      for (other in 0...3) {
        var dot = 0.0;
        for (row in 0...3) dot += cameraWorld.element(column * 4 + row) * cameraWorld.element(other * 4 + row);
        if (Math.abs(dot - (column == other ? 1.0 : 0.0)) > 1e-5) throw "Camera pose must be rigid";
      }
    }
    final determinant = cameraWorld.element(0)
      * (cameraWorld.element(5) * cameraWorld.element(10) - cameraWorld.element(9) * cameraWorld.element(6))
      - cameraWorld.element(4)
      * (cameraWorld.element(1) * cameraWorld.element(10) - cameraWorld.element(9) * cameraWorld.element(2))
      + cameraWorld.element(8)
      * (cameraWorld.element(1) * cameraWorld.element(6) - cameraWorld.element(5) * cameraWorld.element(2));
    if (Math.abs(determinant - 1) > 1e-5) throw "Camera pose must preserve handedness";
    if (Math.abs(cameraWorld.element(3)) + Math.abs(cameraWorld.element(7)) + Math.abs(cameraWorld.element(11)) > 1e-5
      || Math.abs(cameraWorld.element(15) - 1) > 1e-5) {
      throw "Camera pose must be affine";
    }
    final view = [for (_ in 0...16) 0.0];
    for (column in 0...3) {
      view[column * 4] = -cameraWorld.element(4 + column);
      view[column * 4 + 1] = cameraWorld.element(8 + column);
      view[column * 4 + 2] = cameraWorld.element(column);
    }
    for (row in 0...3) {
      for (column in 0...3) {
        view[12 + row] -= view[column * 4 + row]
          * cameraWorld.element(12 + column);
      }
    }
    view[15] = 1;
    final c = profiler.calibration;
    final near = c.nearMeters * sceneUnitsPerMeter;
    final far = c.farMeters * sceneUnitsPerMeter;
    final focal = 1 / Math.tan(c.fovY / 2);
    final projection = [for (_ in 0...16) 0.0];
    projection[0] = focal * c.height / c.width;
    projection[5] = focal;
    projection[10] = (far + near) / (far - near);
    projection[11] = 1;
    projection[14] = -2 * far * near / (far - near);
    final result = Transform();
    for (column in 0...4) {
      for (row in 0...4) {
        var value = 0.0;
        for (index in 0...4) value += projection[index * 4 + row] * view[column * 4 + index];
        result.set(column * 4 + row, value);
      }
    }
    return result;
  }
}
