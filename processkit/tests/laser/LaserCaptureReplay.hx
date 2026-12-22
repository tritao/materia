import processkit.perception.LaserSeamEstimator;
import sensorkit.DepthLaserProfiler;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.LaserProfile;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Replays the exact diagnostic packet from the rendered CAD laser gate. */
class LaserCaptureReplay {
  static function vector(values:Array<Float>):Vec3 return new Vec3(values[0], values[1], values[2]);
  static function point(values:Array<Float>):LaserPoint return new LaserPoint(values[0], values[1], values[2]);

  static function reqObject(value:Null<JsonValue>, name:String):JsonObject {
    var obj = value == null ? null : value.asObject();
    if (obj == null) throw 'Missing object $name';
    return obj;
  }

  static function reqList(value:Null<JsonValue>, name:String):Array<JsonValue> {
    var list = value == null ? null : value.asList();
    if (list == null) throw 'Missing list $name';
    return list;
  }

  static function reqNumber(obj:JsonObject, name:String):Float {
    var v = obj.number(name);
    if (v == null) throw 'Missing number $name';
    return v;
  }

  static function reqString(obj:JsonObject, name:String):String {
    var v = obj.string(name);
    if (v == null) throw 'Missing string $name';
    return v;
  }

  static function reqFloats(obj:JsonObject, name:String):Array<Float>
    return [for (item in reqList(obj.field(name), name)) {
      var n = item.asNumber();
      if (n == null) throw 'Expected number in $name';
      n;
    }];

  static function main():Int {
    if (std.process.Environment.arguments().length != 1 && std.process.Environment.arguments().length != 2)
      throw "Supply a recorded CAD laser capture and optional requested leg in metres";
    var data = reqObject(Json.parse(Files.readText(std.process.Environment.arguments()[0]).unwrap()).unwrap(), "root");
    if (reqString(data, "format") != "materia.laser-diagnostic" || reqNumber(data, "version") != 1)
      throw "Unsupported laser diagnostic format";
    var values = [for (entry in reqList(data.field("points"), "points"))[for (coord in reqList(entry, "point")) {
      var n = coord.asNumber();
      if (n == null) throw "Invalid point coordinate";
      n;
    }]];
    var position = reqFloats(data, "cameraPosition");
    var rotation = reqFloats(data, "cameraRotation");
    var camera = Transform3.from(vector(position), new Quat(rotation[0], rotation[1], rotation[2], rotation[3]));
    var cal = reqObject(data.field("calibration"), "calibration");
    var normal = reqFloats(cal, "normal");
    var axis = reqFloats(cal, "axis");
    var calibration = new LaserCalibration(reqNumber(cal, "width").toInt(), reqNumber(cal, "height").toInt(),
      reqNumber(cal, "fovY"), reqNumber(cal, "nearMeters"), reqNumber(cal, "farMeters"), point(normal),
      reqNumber(cal, "offset"), point(axis), reqNumber(cal, "maxSurfaceStepMeters"));
    var sequence = reqNumber(data, "sequence").toInt();
    var captureTime = reqNumber(data, "captureTime");
    var deliveryTime = reqNumber(data, "deliveryTime");
    var clock = reqString(data, "clock");
    var reconstructed = new DepthLaserProfiler(calibration).observe(Files.read(reqString(data, "rawDepth")).unwrap(),
      "replay", sequence, captureTime, deliveryTime, clock).points;
    if (reconstructed.length != values.length) throw "Recorded depth does not reproduce the rejected profile";
    for (index in 0...values.length) {
      var expected = values[index], actual = reconstructed[index];
      if (Math.abs(actual.x - expected[0]) + Math.abs(actual.y - expected[1]) + Math.abs(actual.z - expected[2])
        > 1e-12)
        throw "Recorded depth does not reproduce the rejected profile";
    }
    println('Raw depth reproduces ${reconstructed.length} measured stripe points');
    var profile = new LaserProfile("replay", sequence, captureTime, deliveryTime, clock,
      [for (value in values) point(value)]);
    var segments = reqList(data.field("segments"), "segments");
    var segment = reqObject(segments[0], "segment");
    var start = reqFloats(segment, "start"), stop = reqFloats(segment, "stop");
    var a = reqFloats(segment, "faceA"), b = reqFloats(segment, "faceB");
    var nominal = vector(start), tangent = vector(stop).sub(nominal).normalized();
    var limits = std.process.Environment.arguments().length == 2
      ? processkit.perception.LaserSeamEstimator.LaserSeamLimits
      .forFillet(Float.parse((std.process.Environment.arguments()[1]).trim()).unwrapOr(Float.NaN)) : null;
    var result = new LaserSeamEstimator(limits).estimate(profile, calibration, camera, nominal, tangent, vector(a),
      vector(b));
    println('Recorded CAD capture: correction ${result.correction.norm() * 1000} mm, residual ${result.maxResidualMeters * 1000} mm');
    return 0;
  }
}
