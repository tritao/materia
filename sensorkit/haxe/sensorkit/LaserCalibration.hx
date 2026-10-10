package sensorkit;

import sensorkit.LaserProfile.LaserPoint;

/** Pinhole and laser-sheet calibration, with all distances in metres. */
class LaserCalibration {
  public final width:Int;
  public final height:Int;
  public final fovY:Float;
  public final nearMeters:Float;
  public final farMeters:Float;
  public final normal:LaserPoint;
  /** Sheet equation normal dot point = offsetMeters in the camera frame. */
  public final offsetMeters:Float;
  public final axis:LaserPoint;
  /** Reject interpolation across an occlusion boundary larger than this gap. */
  public final maxSurfaceStepMeters:Float;

  public function new(width:Int, height:Int, fovY:Float, nearMeters:Float, farMeters:Float,
      normal:LaserPoint, offsetMeters:Float, axis:LaserPoint, maxSurfaceStepMeters:Float) {
    if (width < 2 || height < 2 || width > Std.int(536870911 / height) ||
        !Math.isFinite(fovY) || fovY <= 0 || fovY >= Math.PI ||
        !Math.isFinite(nearMeters) || nearMeters <= 0 || !Math.isFinite(farMeters) || farMeters <= nearMeters ||
        normal == null || axis == null || !Math.isFinite(offsetMeters) ||
        !Math.isFinite(maxSurfaceStepMeters) || maxSurfaceStepMeters <= 0)
      throw "Invalid laser calibration";
    var normalLength = dot(normal, normal), axisLength = dot(axis, axis);
    if (Math.abs(normalLength - 1) > 1e-6 || Math.abs(axisLength - 1) > 1e-6 || Math.abs(dot(normal, axis)) > 1e-6)
      throw "Laser sheet normal and transverse axis must be orthonormal";
    this.width = width; this.height = height; this.fovY = fovY;
    this.nearMeters = nearMeters; this.farMeters = farMeters;
    this.normal = normal; this.offsetMeters = offsetMeters; this.axis = axis;
    this.maxSurfaceStepMeters = maxSurfaceStepMeters;
  }

  public static function dot(a:LaserPoint, b:LaserPoint):Float return a.x*b.x + a.y*b.y + a.z*b.z;
}
