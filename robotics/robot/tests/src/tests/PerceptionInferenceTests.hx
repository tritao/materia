package tests;

import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.deployment.SerialDeployment;
import materia.robot.inference.InferenceSession;
import materia.robot.inference.ObjectDetectorPipeline;
import materia.robot.perception.PerceptionHost;
import materia.robot.perception.PerceptionPipelineRegistry;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.streams.CameraImage;
import materia.robot.streams.ImageDetectionObservation;
import std.Int64;
import std.bytes.Bytes;

class PerceptionInferenceTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function throws(call:() -> Void, fragment:String):Void {
    var message = "";
    try call() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }
  static function fixture(name:String):String {
    var root = std.fs.Files.workingDirectory().toString() + "/robotics/robot/tests/fixtures/device-deployment/";
    if (!std.fs.Files.metadata(root + name).isOk()) {
      root = std.fs.Files.workingDirectory().toString()
        + "/fixtures/device-deployment/";
    }
    return root + name;
  }
  static function frame(sequence:Int):SensorFrame {
    final pixels = Bytes.alloc(8 * 4 * 3);
    for (i in 0...pixels.length) pixels.set(i, 51);
    return SensorFrame("front_camera", "camera", "frame/front-camera", Int64.ofInt(sequence),
      Int64.ofInt(100 + sequence), [], {
        receivedTimestampNs: Int64.fromFloat(200 + sequence * 100000000.0),
        linkId: "link/base",
        sourceClockId: "camera.clock",
        receivedClockId: "host.monotonic",
        image: CameraImage(8, 4, "rgb8", pixels)
      });
  }
  static function wait(host:PerceptionHost):ImageDetectionObservation {
    for (_ in 0...500) {
      final found = host.poll();
      if (found.length > 0) return found[0];
      std.time.Clock.sleep(0.005);
    }
    throw "Detector did not finish";
  }
  public static function run():Int {
    ObjectDetectorPipeline.install();
    final deployment = SerialDeployment(fixture("perception-valid.json"));
    check(deployment.perception.length == 1, "v5 deployment loads perception");
    check(deployment.perception[0].host == "robotd" && deployment.perception[0].consumers.length == 2,
      "host and consumers stay independent");
    for (name in [
      "unknown-key",
      "unknown-option",
      "bad-digest",
      "bad-input",
      "non-camera",
      "null-frame",
      "round-trip",
      "duplicate-id",
      "unknown-pipeline",
      "bad-consumer"
    ]) {
      throws(() -> SerialDeployment(fixture('perception-$name.json')), switch name {
        case "unknown-key":
          "unknown perception key";
        case "unknown-option":
          "unknown perception options key";
        case "bad-digest":
          "SHA-256 mismatch";
        case "bad-input", "non-camera", "null-frame":
          "camera with an existing frame";
        case "round-trip":
          "network round trip";
        case "duplicate-id":
          "duplicate perception id";
        case "unknown-pipeline":
          "unknown perception pipeline";
        case _:
          "unsupported perception consumer";
      });
    }
    final plain = SerialDeployment(fixture("deployment.json"));
    check(plain.perception.length == 0, "a deployment without perception loads");
    check(plain.controller == deployment.controller, "perception section stays outside the device configuration");
    final dynamicDeployment = SerialDeployment(fixture("perception-dynamic.json"));
    final dynamicConfig = dynamicDeployment.perception[0];
    check(dynamicConfig.threads == 2 && dynamicConfig.dynamicWidth == 4 && dynamicConfig.dynamicHeight == 4,
      "deployment carries worker thread count and dynamic input dimensions");
    final dynamicHost = PerceptionHost([PerceptionPipelineRegistry.create(dynamicConfig, "robotd/dynamic")]);
    dynamicHost.submit(frame(6));
    check(wait(dynamicHost).detections.length == 1,
      "dynamic-height and dynamic-width ONNX model runs through deployment");
    dynamicHost.dispose();
    final config = deployment.perception[0];
    final direct = PerceptionHost([PerceptionPipelineRegistry.create(config, "robotd/front_objects")]);
    final source = frame(7);
    direct.submit(source);
    final observation = wait(direct);
    check(observation.detections.length == 1, "NMS removes the lower-scoring overlap");
    final box = observation.detections[0];
    check(Math.abs(box.x - 2) < 0.01
      && Math.abs(box.width - 4) < 0.01 && Math.abs(box.y) < 0.01 && Math.abs(box.height - 4) < 0.01,
      "letterbox output maps to source-image pixels");
    check(observation.sequence == source.sequence && observation.sourceTimestampNs == source.sourceTimestampNs
      && observation.receivedTimestampNs == source.receivedTimestampNs
      && observation.sourceClockId == source.sourceClockId && observation.receivedClockId == source.receivedClockId
      && observation.sourceFrameId == source.frameId && Int64.compare(observation.completedTimestampNs,
      Int64.ofInt(0)) > 0,
      "observation retains provenance and separate clocks");
    check(observation.modelDigest == InferenceSession.modelDigest(config.modelPath),
      "model digest is actual file digest");
    final modelDir = config.modelPath.splitOnceLast("/");
    final nhwcPath = (modelDir == null ? "" : modelDir.before + "/") + "detector_nhwc.onnx";
    final nhwc = InferenceSession(nhwcPath);
    final stride = 8 * 3 + 5;
    final padded = Bytes.alloc(stride * 4);
    for (row in 0...4) {
      for (column in 0...24) padded.set(row * stride + column, 51);
    }
    nhwc.submitRgb8(Int64.ofInt(1), 8, 4, padded, 4, 4, {layout: 2, padding: 0.0, scale: 1.0 / 255.0, stride: stride});
    var nhwcResult:Null<materia.robot.inference.InferenceSession.InferenceResult> = null;
    for (_ in 0...500) {
      nhwcResult = nhwc.poll();
      if (nhwcResult != null) break;
      std.time.Clock.sleep(0.005);
    }
    check(nhwcResult != null && nhwcResult.status == 0 && nhwcResult.sourceWidth == 8 && nhwcResult.sourceHeight == 4
      && Math.abs(nhwcResult.imageScale - 0.5) < 1e-6 && Math.abs(nhwcResult.padY - 1) < 1e-6,
      "NHWC Haxe submission keeps padded stride and non-square letterbox geometry");
    nhwc.dispose();
    direct.dispose();

    final high = ObjectDetectorPipeline("robotd/high",
      "high",
      "front_camera",
      "model",
      config.modelPath,
      config.modelSha256,
      {scoreThreshold: 0.95});
    final highHost = PerceptionHost([high]);
    highHost.submit(frame(8));
    check(wait(highHost).detections.length == 0, "threshold produces an empty result");
    highHost.dispose();

    final bad = ObjectDetectorPipeline("robotd/bad",
      "bad",
      "front_camera",
      "model",
      config.modelPath,
      config.modelSha256);
    final jpeg = SensorFrame("front_camera", "camera", "frame/front-camera", Int64.ofInt(1), Int64.ofInt(1), [], {
      receivedTimestampNs: Int64.ofInt(2),
      linkId: "link/base",
      sourceClockId: "camera.clock",
      receivedClockId: "host.monotonic",
      image: CameraImage(8, 4, "jpeg", Bytes.ofString("jpeg"))
    });
    throws(() -> bad.submit(jpeg), "rgb8");
    bad.dispose();

    final recording = RobotRecording();
    for (sequence in 7...10) {
      final recordedFrame = frame(sequence);
      recording.recordSensor("robot-a", recordedFrame);
      recording.recordSnapshot(RobotSnapshot("robot-a", Int64.ofInt(sequence), Int64.ofInt(100 + sequence), {
        positions: [],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(200 + sequence),
        sensors: [recordedFrame],
        sourceClockId: "robot.clock",
        receivedClockId: "host.monotonic"
      }));
    }
    final replay = ReplayRobot("robot-a", recording);
    final replayHost = PerceptionHost([PerceptionPipelineRegistry.create(config, "robotd/front_objects")]);
    final directReplay = PerceptionHost([PerceptionPipelineRegistry.create(config, "robotd/front_objects")]);
    for (sequence in 7...10) {
      if (sequence > 7) check(replay.advance(), "replay advances to the next recorded frame");
      final replayFrame = replay.streams().latestFrames()[0];
      replayHost.submit(replayFrame);
      directReplay.submit(frame(sequence));
      final replayed = wait(replayHost);
      final expected = wait(directReplay);
      check(replayed.producerId == expected.producerId && replayed.pipelineId == expected.pipelineId
        && replayed.sensorId == expected.sensorId && replayed.modelId == expected.modelId
        && replayed.modelDigest == expected.modelDigest && replayed.sourceFrameId == expected.sourceFrameId
        && replayed.sequence == expected.sequence && replayed.sourceTimestampNs == expected.sourceTimestampNs
        && replayed.receivedTimestampNs == expected.receivedTimestampNs
        && replayed.sourceClockId == expected.sourceClockId && replayed.receivedClockId == expected.receivedClockId
        && replayed.completedClockId == expected.completedClockId && replayed.droppedFrames == expected.droppedFrames
        && replayed.detections.length == expected.detections.length && Math.abs(replayed.detections[0].x
        - expected.detections[0].x) < 1e-6 && Math.abs(replayed.detections[0].y - expected.detections[0].y) < 1e-6
        && Math.abs(replayed.detections[0].width - expected.detections[0].width) < 1e-6
        && Math.abs(replayed.detections[0].height - expected.detections[0].height) < 1e-6
        && replayed.detections[0].label == expected.detections[0].label
        && replayed.detections[0].score == expected.detections[0].score,
        "recorded multi-frame replay reproduces every observation field except completion time");
    }
    directReplay.dispose();
    replayHost.dispose();
    replay.close();
    println('RobotKit perception inference tests passed ($assertions assertions)');
    return assertions;
  }
}
