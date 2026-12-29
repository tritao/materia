package materia.sensor.laser;

import materia.sensor.laser.LaserProfile.LaserPoint;

/** Laser-sheet plane and continuity parameters in the camera frame. */
typedef LaserSheetSpec = {
  normal:LaserPoint,
  offsetMeters:Float,
  axis:LaserPoint,
  maxSurfaceStepMeters:Float
}

/** Pinhole and laser-sheet calibration, with all distances in metres. */
class LaserCalibration {
  public final normal:LaserPoint;
  /** Sheet equation normal dot point = offsetMeters in the camera frame. */
  public final offsetMeters:Float;
  public final axis:LaserPoint;
  /** Reject interpolation across an occlusion boundary larger than this gap. */
  public final maxSurfaceStepMeters:Float;

  public function new(public final width:Int, public final height:Int, public final fovY:Float,
      public final nearMeters:Float, public final farMeters:Float, sheet:LaserSheetSpec) {
    final normal = sheet.normal;
    final offsetMeters = sheet.offsetMeters;
    final axis = sheet.axis;
    final maxSurfaceStepMeters = sheet.maxSurfaceStepMeters;
    if (width < 2 || height < 2 || width > (536870911 / height).toInt() || !Math.isFinite(fovY) || fovY <= 0
      || fovY >= Math.PI || !Math.isFinite(nearMeters) || nearMeters <= 0 || !Math.isFinite(farMeters)
      || farMeters <= nearMeters || !Math.isFinite(offsetMeters) || !Math.isFinite(maxSurfaceStepMeters)
      || maxSurfaceStepMeters <= 0) {
      throw "Invalid laser calibration";
    }
    final normalLength = dot(normal, normal);
    final axisLength = dot(axis, axis);
    if (Math.abs(normalLength - 1) > 1e-6 || Math.abs(axisLength - 1) > 1e-6 || Math.abs(dot(normal, axis)) > 1e-6)
      throw "Laser sheet normal and transverse axis must be orthonormal";
    this.normal = normal;
    this.offsetMeters = offsetMeters;
    this.axis = axis;
    this.maxSurfaceStepMeters = maxSurfaceStepMeters;
  }

  public static function dot(a:LaserPoint, b:LaserPoint):Float return a.x * b.x + a.y * b.y + a.z * b.z;
}
