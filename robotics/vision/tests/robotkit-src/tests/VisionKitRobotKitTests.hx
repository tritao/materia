package tests;

import materia.robot.core.SensorFrame;
import materia.robot.deployment.SerialDeployment;
import materia.robot.inference.ObjectDetectorPipeline;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Sensor;
import materia.robot.perception.FiducialPerception;
import materia.robot.perception.FiducialTargetConfig;
import materia.robot.perception.ImageDetectionLifter;
import materia.robot.perception.VisionKitFiducialDetector;
import materia.robot.streams.CameraImage;
import materia.robot.streams.ImageDetection;
import materia.robot.streams.ImageDetectionObservation;
import materia.spatial.Transform3;
import materia.vision.CameraCalibration;
import materia.vision.CameraModel;
import materia.vision.ImageView;
import materia.vision.MarkerDetector;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class VisionKitRobotKitTests {
  static function main():Void {
    final width = 640;
    final height = 480;
    final pixels = Bytes.alloc(width * height * 3);
    for (i in 0...pixels.length) pixels.set(i, 255);
    // OpenCV 4.14's DICT_4X4_50 marker 7, including its one-cell black border.
    final rows = ["000000", "011000", "001000", "011110", "000100", "000000"];
    for (y in 0...120) {
      for (x in 0...120) {
        final row = rows[(y / 20).toInt()];
        if (row.utf8Bytes().get((x / 20).toInt()) == "0".code) {
          final offset = ((180 + y) * width + 260 + x) * 3;
          pixels.set(offset, 0);
          pixels.set(offset + 1, 0);
          pixels.set(offset + 2, 0);
        }
      }
    }
    final model = CameraModel(width, height, 500, 500, 320, 240);
    final calibration = CameraCalibration(model, 0.1, "2026-09-29T00:00:00Z", "synthetic marker", "test");
    final frame = SensorFrame("cam", "camera", "cam-frame", Int64.ofInt(1), Int64.ofInt(100), [], {
      receivedTimestampNs: Int64.ofInt(110),
      linkId: "",
      sourceClockId: "camera.clock",
      receivedClockId: "host.clock",
      image: CameraImage(width, height, "rgb8", pixels)
    });
    final detector = VisionKitFiducialDetector(calibration, MarkerDetector.ARUCO_4X4_50, 0.24);
    final markers = detector.detect(frame);
    if (markers.length != 1 || markers[0].markerId != 7
      || markers[0].pose3 == null) {
      throw "VisionKit RobotKit adapter did not recover marker 7";
    }
    final pose:Transform3 = markers[0].pose3 ?? throw Exception("Missing pose");
    if (pose.x < 0.9 || pose.x > 1.1) throw "Marker metric pose is wrong";
    final perception = FiducialPerception("cam", [FiducialTargetConfig(7, "pallet", 1.0, 0.8, 0.15)], 0.2);
    final snapshot = perception.observeCameraFrames([frame], detector);
    if (snapshot.pallets().length != 1 || snapshot.detections().length != 1
      || snapshot.detections()[0].frameId != "cam-frame") {
      throw "FiducialPerception did not consume VisionKit marker";
    }
    detector.dispose();
    for (y in 0...120) {
      for (x in 0...120) {
        final row = rows[(y / 20).toInt()];
        if (row.utf8Bytes().get((x / 20).toInt()) == "0".code) {
          final offset = ((180 + y) * width + 80 + x) * 3;
          pixels.set(offset, 0);
          pixels.set(offset + 1, 0);
          pixels.set(offset + 2, 0);
        }
      }
    }
    final direct = MarkerDetector(MarkerDetector.ARUCO_4X4_50);
    final crowded = direct.detect(ImageView(width, height, width * 3, 1, pixels), model, 0.24, 1);
    if (crowded.length != 2) throw "Marker detection did not grow its result buffer";
    direct.dispose();
    testLifting();
    testDeployment();
    trace("VisionKit RobotKit integration passed");
  }

  static function testLifting():Void {
    final camera = CameraModel(16, 12, 8, 8, 8, 6);
    final rgb = SensorFrame("rgb", "camera", "cam", Int64.ofInt(7), Int64.ofInt(100), [], {
      receivedTimestampNs: Int64.ofInt(110),
      linkId: "",
      sourceClockId: "source",
      receivedClockId: "host",
      image: CameraImage(16, 12, "rgb8", Bytes.alloc(16 * 12 * 3))
    });
    final depthBytes = Bytes.alloc(16 * 12 * 4);
    for (i in 0...16 * 12) depthBytes.setFloat(i * 4, 2.0);
    final depth = SensorFrame("depth", "camera", "cam", Int64.ofInt(7), Int64.ofInt(100), [], {
      receivedTimestampNs: Int64.ofInt(110),
      linkId: "",
      sourceClockId: "source",
      receivedClockId: "host",
      image: CameraImage(16, 12, "depth32f", depthBytes)
    });
    final digest = "0000000000000000000000000000000000000000000000000000000000000000";
    final box = ImageDetection("crate", 0.9, 8, 5, 2, 2);
    final observation = ImageDetectionObservation({
      producerId: "test",
      pipelineId: "model",
      sensorId: "rgb",
      modelId: "model",
      modelDigest: digest,
      sourceFrameId: "cam"
    },
      {
        sequence: Int64.ofInt(7),
        sourceTimestampNs: Int64.ofInt(100),
        receivedTimestampNs: Int64.ofInt(110),
        sourceClockId: "source",
        receivedClockId: "host",
        completedTimestampNs: Int64.ofInt(120),
        completedClockId: "host"
      },
      [box],
      0);
    final source = (_:SensorFrame) -> observation;
    final lifter = ImageDetectionLifter(camera, "rgb", source, "depth");
    final value = lifter.observe([rgb, depth]).detections()[0];
    if (Math.abs(value.pose.x - 2) > 1e-5 || Math.abs(value.pose.y + 0.25) > 1e-5
      || value.frameId != "cam" || value.sourceClockId != "source") {
      throw "Depth lifting position or metadata is wrong";
    }
    final stale = SensorFrame("depth", "camera", "cam", Int64.ofInt(8), Int64.ofInt(100), [], {
      receivedTimestampNs: Int64.ofInt(110),
      linkId: "",
      sourceClockId: "source",
      receivedClockId: "host",
      image: depth.image
    });
    try {
      lifter.observe([rgb, stale]);
      throw "Stale depth was accepted";
    } catch (error:Exception) {
      if ('$error' == "Stale depth was accepted") throw error;
    }
    final wrongTime = SensorFrame("depth", "camera", "cam", Int64.ofInt(7), Int64.ofInt(101), [], {
      receivedTimestampNs: Int64.ofInt(110),
      linkId: "",
      sourceClockId: "source",
      receivedClockId: "host",
      image: depth.image
    });
    try {
      lifter.observe([rgb, wrongTime]);
      throw "Mismatched timestamp was accepted";
    } catch (error:Exception) {
      if ('$error' == "Mismatched timestamp was accepted") throw error;
    }
    final pitch = Math.PI / 4;
    final mount = Transform3(0, 0, 1, 0, Math.sin(pitch / 2), 0, Math.cos(pitch / 2));
    final groundBox = ImageDetection("crate", 0.9, 7, 5, 2, 1);
    final groundObservation = ImageDetectionObservation({
      producerId: "test",
      pipelineId: "model",
      sensorId: "rgb",
      modelId: "model",
      modelDigest: digest,
      sourceFrameId: "cam"
    },
      {
        sequence: Int64.ofInt(7),
        sourceTimestampNs: Int64.ofInt(100),
        receivedTimestampNs: Int64.ofInt(110),
        sourceClockId: "source",
        receivedClockId: "host",
        completedTimestampNs: Int64.ofInt(120),
        completedClockId: "host"
      },
      [groundBox],
      0);
    final ground = ImageDetectionLifter(camera, "rgb", _ -> groundObservation, null, "body", mount);
    final floor = ground.observe([rgb]).detections()[0];
    if (Math.abs(floor.pose.x - 1) > 1e-5
      || Math.abs(floor.pose.y) > 1e-5 || floor.frameId != "body") {
      throw "Ground lifting position is wrong";
    }
    final unchanged = ObjectDetectorPipeline.undistortBoxes(camera, [box])[0];
    if (Math.abs(unchanged.x - box.x) > 1e-5
      || Math.abs(unchanged.y - box.y) > 1e-5) {
      throw "Pinhole box undistortion changed pixel coordinates";
    }
  }

  static function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
    final out:Array<JsonField> = [];
    var replaced = false;
    for (entry in obj) {
      if (entry.name == name) {
        out.push(JsonField(name, value));
        replaced = true;
      } else {
        out.push(entry);
      }
    }
    if (!replaced) out.push(JsonField(name, value));
    return JsonObject.of(out);
  }

  static function testDeployment():Void {
    final root = "../../robot/tests/fixtures/device-deployment/";
    final directory = std.fs.Files.workingDirectory().toString() + "/build/robotkit/deployment-fixture";
    std.fs.Files.createDirectory(directory).unwrap();
    writeRobot(root, directory, "camera");
    std.fs.Files.write(directory + "/layout.json", std.fs.Files.read(root + "layout.json").unwrap()).unwrap();
    final deployment = Json.parse(std.fs.Files.readText(root + "deployment.json").unwrap()).unwrap().asObject();
    if (deployment == null) throw "deployment.json must be a JSON object";
    final bytes = Bytes.ofString(calibrationJson());
    std.fs.Files.write(directory + "/camera.json", bytes).unwrap();
    final validHash = Sha256.digest(Bytes.ofString(bytes.toString())).toHex();
    final row = JsonObject.of([
      JsonField("sensorId", Text("sensor/cam")),
      JsonField("calibration", Text("camera.json")),
      JsonField("sha256", Text(validHash))
    ]);
    final path = directory + "/deployment.json";
    function writeDeployment(dep:JsonObject, r:JsonObject):Void std.fs.Files.writeText(path,
      Json.print(Object(withField(dep, "cameras", List([Object(r)]))))).unwrap();
    writeDeployment(deployment, row);
    final parsed = SerialDeployment(path);
    if (!parsed.cameras.exists("sensor/cam")
      || parsed.cameras.get("sensor/cam").model.width != 640) {
      throw "Camera deployment was not loaded";
    }
    writeDeployment(deployment,
      withField(row, "sha256", Text("0000000000000000000000000000000000000000000000000000000000000000")));
    expectInvalid(path);
    final invalidBytes = Bytes.ofString("{}");
    std.fs.Files.write(directory + "/camera.json", invalidBytes).unwrap();
    writeDeployment(deployment,
      withField(row, "sha256", Text(Sha256.digest(Bytes.ofString(invalidBytes.toString())).toHex())));
    expectInvalid(path);
    std.fs.Files.write(directory + "/camera.json", bytes).unwrap();
    writeDeployment(deployment, withField(row, "sensorId", Text("missing")));
    expectInvalid(path);
    writeDeployment(deployment, withField(row, "calibration", Text("../camera.json")));
    expectInvalid(path);
    writeDeployment(deployment, withField(row, "extra", Integer(Int64.ofInt(1))));
    expectInvalid(path);
    writeDeployment(withField(deployment, "schemaVersion", Integer(Int64.ofInt(5))), row);
    expectInvalid(path);
    writeRobot(root, directory, "lidar");
    writeDeployment(deployment, row);
    expectInvalid(path);
  }

  /** The fixture's robot with one more sensor, `sensor/cam`, of the given kind. */
  static function writeRobot(root:String, directory:String, kind:String):Void {
    final model:RobotModel = RobotModelCodec.decode(std.fs.Files.read(root + "robot.json").unwrap());
    model.addSensor(Sensor("camera", kind, 30, "sensor/cam"));
    std.fs.Files.write(directory + "/robot.json", RobotModelCodec.encode(model)).unwrap();
  }

  static function calibrationJson():String {
    return CameraCalibration(CameraModel(640, 480, 500, 500, 320, 240),
      0.1,
      "2026-09-29T00:00:00Z",
      "test",
      "fixture").toJson();
  }

  static function expectInvalid(path:String):Void {
    try {
      SerialDeployment(path);
    } catch (_:Exception) {
      return;
    }
    throw "Invalid camera deployment was accepted";
  }
}
