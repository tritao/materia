import sensorkit.LaserProfile;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.LaserCalibration;
import processkit.perception.LaserSeamEstimator;
import robotkit.spatial.Vec3;
import robotkit.spatial.Transform3;
import robotkit.spatial.Quat;

/** Replays the exact diagnostic packet from the rendered CAD laser gate. */
class LaserCaptureReplay {
  static function vector(values:Array<Float>):Vec3 return new Vec3(values[0],values[1],values[2]);
  static function point(values:Array<Float>):LaserPoint return new LaserPoint(values[0],values[1],values[2]);
  static function main():Int {
    if (Sys.args().length != 1 && Sys.args().length != 2) throw "Supply a recorded CAD laser capture and optional requested leg in metres";
    var data:Dynamic = haxe.Json.parse(sys.io.File.getContent(Sys.args()[0]));
    if(data.format!="materia.laser-diagnostic" || data.version!=1)throw "Unsupported laser diagnostic format";
    var values:Array<Array<Float>> = cast data.points;
    var position:Array<Float> = cast data.cameraPosition;
    var rotation:Array<Float> = cast data.cameraRotation;
    var camera = new Transform3(vector(position),new Quat(rotation[0],rotation[1],rotation[2],rotation[3]));
    var normal:Array<Float> = cast data.calibration.normal;
    var axis:Array<Float> = cast data.calibration.axis;
    var calibration = new LaserCalibration(cast data.calibration.width,cast data.calibration.height,
      cast data.calibration.fovY,cast data.calibration.nearMeters,cast data.calibration.farMeters,point(normal),
      cast data.calibration.offset,point(axis),cast data.calibration.maxSurfaceStepMeters);
    var reconstructed=new sensorkit.DepthLaserProfiler(calibration).observe(sys.io.File.getBytes(cast data.rawDepth),
      "replay",cast data.sequence,cast data.captureTime,cast data.deliveryTime,cast data.clock).points;
    if(reconstructed.length!=values.length)throw "Recorded depth does not reproduce the rejected profile";
    for(index in 0...values.length) {
      var expected=values[index],actual=reconstructed[index];
      if(Math.abs(actual.x-expected[0])+Math.abs(actual.y-expected[1])+Math.abs(actual.z-expected[2])>1e-12)
        throw "Recorded depth does not reproduce the rejected profile";
    }
    Sys.println('Raw depth reproduces ${reconstructed.length} measured stripe points');
    var profile = new LaserProfile("replay",cast data.sequence,cast data.captureTime,
      cast data.deliveryTime,cast data.clock,[for (value in values) point(value)]);
    var segments:Array<Dynamic> = cast data.segments;
    var segment:Dynamic = segments[0];
    var start:Array<Float> = cast segment.start, stop:Array<Float> = cast segment.stop;
    var a:Array<Float> = cast segment.faceA, b:Array<Float> = cast segment.faceB;
    var nominal = vector(start), tangent = vector(stop).sub(nominal).normalized();
    var limits=Sys.args().length==2 ? processkit.perception.LaserSeamEstimator.LaserSeamLimits.forFillet(Std.parseFloat(Sys.args()[1])) : null;
    var result = new LaserSeamEstimator(limits).estimate(profile,calibration,camera,nominal,tangent,vector(a),vector(b));
    Sys.println('Recorded CAD capture: correction ${result.correction.norm()*1000} mm, residual ${result.maxResidualMeters*1000} mm');
    return 0;
  }
}
