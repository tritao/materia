package sensorkit;

import std.collections.ReadonlyArray;

/** Metric point in the calibrated camera frame: +X forward, +Z up. */
class LaserPoint {
  public final x:Float;
  public final y:Float;
  public final z:Float;

  public function new(x:Float, y:Float, z:Float) {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw "Invalid laser point";
    this.x = x;
    this.y = y;
    this.z = z;
  }
}

/** One laser-sheet observation. Empty points mean no observed surface, never a nominal seam. */
class LaserProfile {
  public final frame:String;
  public final sequence:Int;
  public final captureTime:Float;
  public final deliveryTime:Float;
  public final clock:String;
  final samples:Array<LaserPoint>;
  public var points(get, never):ReadonlyArray<LaserPoint>;

  function get_points():ReadonlyArray<LaserPoint> return samples;

  public function new(frame:String, sequence:Int, captureTime:Float, deliveryTime:Float, clock:String,
      points:ReadonlyArray<LaserPoint>) {
    if (frame.length == 0 || sequence < 0 || clock.length == 0 || !Math.isFinite(captureTime) || captureTime < 0
      || !Math.isFinite(deliveryTime) || deliveryTime < captureTime) throw "Invalid laser observation stamp";
    this.frame = frame;
    this.sequence = sequence;
    this.captureTime = captureTime;
    this.deliveryTime = deliveryTime;
    this.clock = clock;
    samples = points.copy();
  }
}
