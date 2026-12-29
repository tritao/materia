package materia.sensor.laser;

import std.collections.ReadonlyArray;

/** Metric point in the calibrated camera frame: +X forward, +Z up. */
class LaserPoint {

  public function new(public final x:Float, public final y:Float, public final z:Float) {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw "Invalid laser point";
  }
}

/** One laser-sheet observation. Empty points mean no observed surface, never a nominal seam. */
class LaserProfile {
  final samples:Array<LaserPoint>;
  public var points:ReadonlyArray<LaserPoint> {
    get return samples;
  }

  public function new(public final frame:String, public final sequence:Int, public final captureTime:Float,
      public final deliveryTime:Float, public final clock:String,
      points:ReadonlyArray<LaserPoint>) {
    if (frame == "" || sequence < 0 || clock == "" || !Math.isFinite(captureTime) || captureTime < 0
      || !Math.isFinite(deliveryTime) || deliveryTime < captureTime) {
      throw "Invalid laser observation stamp";
    }
    samples = points.copy();
  }
}
