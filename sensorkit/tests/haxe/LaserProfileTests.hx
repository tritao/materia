import haxe.io.Bytes;
import sensorkit.LaserCalibration;
import sensorkit.DepthLaserProfiler;
import sensorkit.LaserProfile;
import sensorkit.LaserProfile.LaserPoint;

class LaserProfileTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++; if (!value) throw message;
  }
  static function main():Int {
    var c = new LaserCalibration(64,32,0.6,0.01,1,new LaserPoint(0,0,1),0,new LaserPoint(0,-1,0),0.01);
    var profiler = new DepthLaserProfiler(c);
    var depth = Bytes.alloc(c.width*c.height*4);
    function normalized(x:Float):Float return 0.5*(1+(c.farMeters+c.nearMeters-2*c.farMeters*c.nearMeters/x)/(c.farMeters-c.nearMeters));
    for (index in 0...c.width*c.height) depth.setFloat(index*4, normalized(0.2));
    var profile = profiler.observe(depth,"camera",7,1.0,1.02,"simulation");
    check(profile.points.length == c.width,"Sheet must cross each measured column once");
    check(profile.sequence == 7 && profile.captureTime == 1 && profile.deliveryTime == 1.02,"Observation preserves capture and delivery stamps");
    var previous = Math.NEGATIVE_INFINITY;
    for (point in profile.points) {
      check(Math.abs(point.x-0.2)<1e-7 && Math.abs(point.z)<1e-10,"Metric unprojection and sheet intersection differ");
      var along = LaserCalibration.dot(point,c.axis);
      check(along>previous,"Profile is ordered across the calibrated sheet"); previous=along;
    }
    var copy = profile.points; copy.pop();
    check(profile.points.length == c.width,"Caller cannot mutate observation storage");
    for (row in 0...c.height) for (column in 0...c.width)
      depth.setFloat((row*c.width+column)*4,normalized(column<c.width/2 ? 0.2 : 0.5));
    var discontinuity = profiler.observe(depth,"camera",8,2,2.02,"simulation");
    check(discontinuity.points.length == c.width,"Both visible surfaces retain their sheet samples");
    for (point in discontinuity.points)
      check(Math.abs(point.x-0.2)<1e-6 || Math.abs(point.x-0.5)<1e-6,"Occlusion gap creates no invented intermediate surface");
    for (index in 0...c.width*c.height) depth.setFloat(index*4,1);
    check(profiler.observe(depth,"camera",9,3,3.02,"simulation").points.length==0,"Background is a missing observation");
    depth.setFloat(0,Math.NaN); depth.setFloat(4,-1);
    check(profiler.observe(depth,"camera",10,4,4.02,"simulation").points.length==0,"Invalid pixels do not become measured points");
    var rejected = false;
    try profiler.observe(Bytes.alloc(4),"camera",11,5,5.02,"simulation") catch (_:Dynamic) rejected=true;
    check(rejected,"Mismatched depth dimensions must fail");
    rejected=false;
    try new LaserProfile("camera",12,6,5,"simulation",[]) catch (_:Dynamic) rejected=true;
    check(rejected,"Delivery cannot precede capture");
    rejected=false;
    try new LaserCalibration(64,32,0.6,0.01,1,new LaserPoint(0,0,1),0,new LaserPoint(0,0,1),0.01) catch (_:Dynamic) rejected=true;
    check(rejected,"Sheet axis must lie in the calibrated plane");
    Sys.println('Laser profiles: $checks checks passed');
    return 0;
  }
}
