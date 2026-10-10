package sensorkit;

import haxe.io.Bytes;
import sensorkit.LaserProfile.LaserPoint;

/** Intersects the calibrated laser sheet with the measured depth surface. */
class DepthLaserProfiler {
  public final calibration:LaserCalibration;
  public function new(calibration:LaserCalibration) {
    if (calibration == null) throw "Laser profiler needs calibration";
    this.calibration = calibration;
  }

  /** Reads normalized GPU R32F depth. Background and invalid pixels provide no points. */
  public function observe(depth:Bytes, frame:String, sequence:Int, captureTime:Float,
      deliveryTime:Float, clock:String):LaserProfile {
    var c = calibration;
    if (depth == null || depth.length != c.width*c.height*4) throw "Laser depth dimensions differ from calibration";
    var vertices:Array<Null<LaserPoint>> = [];
    var tangent = Math.tan(c.fovY/2), aspect = c.width/c.height;
    for (row in 0...c.height) for (column in 0...c.width) {
      var value = depth.getFloat((row*c.width+column)*4);
      if (!Math.isFinite(value) || value < 0 || value >= 1) { vertices.push(null); continue; }
      var x = 2*c.nearMeters*c.farMeters /
        (c.farMeters+c.nearMeters-(2*value-1)*(c.farMeters-c.nearMeters));
      // Screen right is -Y; image rows increase downwards, opposite camera +Z.
      vertices.push(new LaserPoint(x, -(2*(column+0.5)/c.width-1)*tangent*aspect*x,
        (1-2*(row+0.5)/c.height)*tangent*x));
    }
    var points:Array<LaserPoint> = [];
    for (row in 0...c.height) for (column in 0...c.width) {
      var index = row*c.width+column;
      if (column+1 < c.width) intersect(vertices[index], vertices[index+1], points);
      if (row+1 < c.height) intersect(vertices[index], vertices[index+c.width], points);
    }
    points.sort((a,b) -> {
      var aa = LaserCalibration.dot(a,c.axis), bb = LaserCalibration.dot(b,c.axis);
      return aa < bb ? -1 : aa > bb ? 1 : 0;
    });
    var distinct:Array<LaserPoint> = [];
    for (point in points) {
      var previous = distinct.length == 0 ? null : distinct[distinct.length-1];
      if (previous == null || squaredDistance(previous,point) > 1e-16) distinct.push(point);
    }
    return new LaserProfile(frame, sequence, captureTime, deliveryTime, clock, distinct);
  }

  function intersect(a:Null<LaserPoint>, b:Null<LaserPoint>, out:Array<LaserPoint>):Void {
    if (a == null || b == null) return;
    var c = calibration;
    if (squaredDistance(a,b) > c.maxSurfaceStepMeters*c.maxSurfaceStepMeters) return;
    var da = LaserCalibration.dot(c.normal,a)-c.offsetMeters;
    var db = LaserCalibration.dot(c.normal,b)-c.offsetMeters;
    if (da*db > 0) return;
    if (Math.abs(da) <= 1e-12) out.push(a);
    if (Math.abs(db) <= 1e-12) out.push(b);
    if (Math.abs(da-db) <= 1e-12 || Math.abs(da) <= 1e-12 || Math.abs(db) <= 1e-12) return;
    var fraction = da/(da-db);
    out.push(new LaserPoint(a.x+(b.x-a.x)*fraction, a.y+(b.y-a.y)*fraction, a.z+(b.z-a.z)*fraction));
  }

  static function squaredDistance(a:LaserPoint,b:LaserPoint):Float {
    var x=a.x-b.x,y=a.y-b.y,z=a.z-b.z; return x*x+y*y+z*z;
  }
}
