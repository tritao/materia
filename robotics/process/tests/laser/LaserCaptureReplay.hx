import materia.process.perception.LaserSeamEstimator;
import materia.sensor.laser.DepthLaserProfiler;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserProfile;
import materia.sensor.laser.LaserProfile.LaserPoint;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Replays the exact diagnostic packet from the rendered CAD laser gate. */
class LaserCaptureReplay {
  static function vector(values:Array<Float>):Vec3 return Vec3(values[0], values[1], values[2]);
  static function point(values:Array<Float>):LaserPoint return LaserPoint(values[0], values[1], values[2]);

  static function reqObject(value:Null<JsonValue>, name:String):JsonObject {
    final obj = value?.asObject();
    if (obj == null) throw 'Missing object $name';
    return obj;
  }

  static function reqList(value:Null<JsonValue>, name:String):Array<JsonValue> {
    final list = value?.asList();
    if (list == null) throw 'Missing list $name';
    return list;
  }

  static function reqNumber(obj:JsonObject, name:String):Float {
    final v = obj.number(name);
    if (v == null) throw 'Missing number $name';
    return v;
  }

  static function reqString(obj:JsonObject, name:String):String {
    final v = obj.string(name);
    if (v == null) throw 'Missing string $name';
    return v;
  }

  static function reqFloats(obj:JsonObject, name:String):Array<Float>
    return [for (item in reqList(obj.field(name), name)) {
      final n = item.asNumber();
      if (n == null) throw 'Expected number in $name';
      n;
    }];

  static function main():Int {
    if (std.process.Environment.arguments().length != 1 && std.process.Environment.arguments().length != 2)
      throw "Supply a recorded CAD laser capture and optional requested leg in metres";
    final data = reqObject(Json.parse(Files.readText(std.process.Environment.arguments()[0]).unwrap()).unwrap(),
      "root");
    if (reqString(data, "format") != "materia.laser-diagnostic" || reqNumber(data, "version") != 1)
      throw "Unsupported laser diagnostic format";
    final values = [for (entry in reqList(data.field("points"), "points")) [for (coord in reqList(entry, "point")) {
      final n = coord.asNumber();
      if (n == null) throw "Invalid point coordinate";
      n;
    }]];
    final position = reqFloats(data, "cameraPosition");
    final rotation = reqFloats(data, "cameraRotation");
    final camera = Transform3.from(vector(position), Quat(rotation[0], rotation[1], rotation[2], rotation[3]));
    final cal = reqObject(data.field("calibration"), "calibration");
    final normal = reqFloats(cal, "normal");
    final axis = reqFloats(cal, "axis");
    final calibration = LaserCalibration(reqNumber(cal, "width").toInt(), reqNumber(cal, "height").toInt(),
      reqNumber(cal, "fovY"), reqNumber(cal, "nearMeters"), reqNumber(cal, "farMeters"), {
        normal: point(normal),
        offsetMeters: reqNumber(cal, "offset"),
        axis: point(axis),
        maxSurfaceStepMeters: reqNumber(cal, "maxSurfaceStepMeters")
      });
    final sequence = reqNumber(data, "sequence").toInt();
    final captureTime = reqNumber(data, "captureTime");
    final deliveryTime = reqNumber(data, "deliveryTime");
    final clock = reqString(data, "clock");
    final reconstructed = DepthLaserProfiler(calibration).observe(Files.read(reqString(data, "rawDepth")).unwrap(),
      "replay", sequence, captureTime, deliveryTime, clock).points;
    if (reconstructed.length != values.length) throw "Recorded depth does not reproduce the rejected profile";
    for (index in 0...values.length) {
      final expected = values[index];
      final actual = reconstructed[index];
      if (Math.abs(actual.x - expected[0]) + Math.abs(actual.y - expected[1]) + Math.abs(actual.z - expected[2])
        > 1e-12) {
        throw "Recorded depth does not reproduce the rejected profile";
      }
    }
    println('Raw depth reproduces ${reconstructed.length} measured stripe points');
    final profile = LaserProfile("replay", sequence, captureTime, deliveryTime, clock,
      [for (value in values) point(value)]);
    final segments = reqList(data.field("segments"), "segments");
    final segment = reqObject(segments[0], "segment");
    final start = reqFloats(segment, "start");
    final stop = reqFloats(segment, "stop");
    final a = reqFloats(segment, "faceA");
    final b = reqFloats(segment, "faceB");
    final nominal = vector(start);
    final tangent = vector(stop).sub(nominal).normalized();
    final limits = std.process.Environment.arguments().length == 2
      ? materia.process.perception.LaserSeamEstimator.LaserSeamLimits
      .forFillet(Float.parse((std.process.Environment.arguments()[1]).trim()).unwrapOr(Float.NaN)) : null;
    final result = LaserSeamEstimator(limits).estimate(profile, calibration, camera, nominal, tangent, vector(a),
      vector(b));
    println('Recorded CAD capture: correction ${result.correction.norm() * 1000} mm, residual ${result.maxResidualMeters * 1000} mm');
    return 0;
  }
}
