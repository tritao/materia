import sensorkit.LaserProfile;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.LaserCalibration;
import processkit.perception.LaserSeamEstimator;
import processkit.perception.LaserSeamEstimator.LaserSeamLimits;
import robotkit.spatial.Vec3;
import robotkit.spatial.Transform3;
import robotkit.spatial.Quat;

class LaserSeamTests {
  static var checks=0;
  static function check(value:Bool,message:String):Void {checks++;if(!value)throw message;}
  static function cloud(dx:Float,dy:Float,noise:Float=0,angle:Float=0,count:Int=64):LaserProfile {
    var points:Array<LaserPoint> = [];
    for (index in 0...count) {
      var y=-0.05+0.1*(index+0.5)/count;
      var x=Math.abs(y);
      points.push(new LaserPoint(0.2+dx+x*Math.cos(angle)-y*Math.sin(angle)+noise*Math.sin(index*3.7),
        dy+x*Math.sin(angle)+y*Math.cos(angle),0));
    }
    return new LaserProfile("camera",1,1,1.02,"simulation",points);
  }
  static function main():Int {
    var calibration=new LaserCalibration(64,64,0.6,0.01,1,new LaserPoint(0,0,1),0,new LaserPoint(0,-1,0),0.01);
    var estimator=new LaserSeamEstimator();
    var identity=Transform3.identity();
    var nominal=new Vec3(0.2,0,0),tangent=new Vec3(0,0,1);
    var a=new Vec3(1,-1,0).normalized(),b=new Vec3(1,1,0).normalized();
    for (dx in [-0.002,0.0,0.002]) for (dy in [-0.001,0.0,0.001]) for (angle in [-0.04,0.0,0.04]) {
      var observed=estimator.estimate(cloud(dx,dy,0,angle),calibration,identity,nominal,tangent,a,b);
      check(observed.correction.sub(new Vec3(dx,dy,0)).norm()<1e-9,"Measured intersection must recover displacement and face rotation");
    }
    var noisy=estimator.estimate(cloud(0.002,0.001,0.00002),calibration,identity,nominal,tangent,a,b);
    check(noisy.correction.sub(new Vec3(0.002,0.001,0)).norm()<0.00005,"Bounded profile noise preserves measured correction");
    var capture=new Transform3(new Vec3(0.5,-0.3,0.1),Quat.fromRollPitchYaw(0.2,-0.1,0.5));
    var transformed=estimator.estimate(cloud(0.002,0.001),calibration,capture,capture.transformPoint(nominal),
      capture.transformVector(tangent),capture.transformVector(a),capture.transformVector(b));
    check(transformed.correction.sub(capture.transformVector(new Vec3(0.002,0.001,0))).norm()<1e-9,
      "Captured camera pose must transform the measured displacement into the work frame");
    var along=estimator.estimate(cloud(0.002,0.001),calibration,identity,nominal.add(tangent.scale(0.01)),tangent,a,b);
    check(Math.abs(along.correction.z)<1e-12,"Tracking cannot change along-seam progress");
    var failures=0;
    for (profile in [new LaserProfile("camera",2,2,2.02,"simulation",[]),cloud(0.02,0),cloud(0,0,0.003)]) {
      var rejected=false;
      try estimator.estimate(profile,calibration,identity,nominal,tangent,a,b) catch (_:Dynamic) rejected=true;
      check(rejected,"Missing, excessive correction or excessive noise must fail correspondence"); failures++;
    }
    var flat:Array<LaserPoint> = [];
    for(index in 0...64) flat.push(new LaserPoint(0.2,-0.05+index*0.1/64,0));
    var rejected=false;
    try estimator.estimate(new LaserProfile("camera",3,3,3.02,"simulation",flat),calibration,identity,nominal,tangent,a,b)
      catch (_:Dynamic) rejected=true;
    check(rejected,"A single measured face is not a seam");
    rejected=false;
    try estimator.estimate(cloud(0,0),calibration,identity,nominal,new Vec3(1,0,0),a,b) catch (_:Dynamic) rejected=true;
    check(rejected,"A longitudinal laser sheet cannot constrain transverse seam motion");
    var strict = new LaserSeamEstimator(new LaserSeamLimits(6,0.00015,0.12,0.005,1e-9));
    rejected=false;
    try strict.estimate(cloud(0.002,0.001,0.00002,0,512),calibration,identity,nominal,tangent,a,b)
      catch (error:Dynamic) rejected=Std.string(error).indexOf("Ambiguous")>=0;
    check(rejected,"Distinct accepted intersections must fail the configured ambiguity bound");
    rejected=false;
    try estimator.estimate(cloud(0,0),calibration,identity,nominal,tangent,a,a) catch (_:Dynamic) rejected=true;
    check(rejected,"Parallel CAD faces cannot define a measured seam");
    var obscured = [for (point in cloud(0,0).points) if (Math.abs(point.y)>0.015) point];
    rejected=false;
    try estimator.estimate(new LaserProfile("camera",4,4,4.02,"simulation",obscured),calibration,identity,nominal,tangent,a,b)
      catch (_:Dynamic) rejected=true;
    check(rejected,"A hidden joint cannot be inferred by unbounded extrapolation of distant face traces");
    Sys.println('Laser seam estimation: $checks checks passed');
    return 0;
  }
}
