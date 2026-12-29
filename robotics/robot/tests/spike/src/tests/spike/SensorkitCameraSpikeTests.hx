package tests.spike;

import materia.robot.inference.InferenceSession;
import materia.robot.inference.ObjectDetectorPipeline;
import materia.robot.model.Frame;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.perception.PerceptionHost;
import materia.sensor.wire.SensorWireCodec;
import std.Int64;
import std.bytes.Bytes;
import std.wire.MessagePackFrame;

class SensorkitCameraSpikeTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw message;
  static function reject(call:() -> Void):Void {
    var failed = false;
    try call() catch (_:Exception) failed = true;
    check(failed, "invalid sensorkit camera frame was accepted");
  }
  public static function run():Int {
    final root = std.fs.Files.workingDirectory().toString();
    var prefix = root + "/robotics/robot";
    if (!std.fs.Files.metadata(prefix + "/tests/fixtures/sensorkit-camera.hmpk").isOk()) prefix = root + "/../..";
    final wire = std.fs.Files.read(prefix + "/tests/fixtures/sensorkit-camera.hmpk").unwrap();
    final model = RobotModel("spike");
    final link = model.addLink(Link("base", "link/base"));
    final mount = model.addFrame(Frame("camera", link, "frame/front-camera"));
    final sensor = model.addSensor(Sensor("Front camera", "camera", 0, "front_camera"));
    sensor.frame = mount;
    final ids:Map<String, String> = ["50" => "front_camera"];
    final frame = SensorkitCameraAdapter.decode(wire, model, ids);
    check(frame.sensorId == "front_camera"
      && frame.frameId == "frame/front-camera" && frame.linkId == "link/base" && frame.kind == "camera",
      "model metadata lost");
    check(frame.sourceClockId == "sensorkit.sim" && frame.receivedClockId == "sensorkit.sim"
      && Int64.compare(frame.sourceTimestampNs,
      Int64.fromFloat(1250000000.0)) == 0 && Int64.compare(frame.receivedTimestampNs,
      Int64.fromFloat(1375000000.0)) == 0,
      "simulation timestamps or clocks were mixed");
    final image = frame.image;
    check(image != null && image.width == 16 && image.height == 16 && image.encoding == "rgb8",
      "rendered RGBA camera conversion failed");
    if (image == null) throw "rendered RGBA camera image missing";
    final rgb = image.bytes();
    final center = (8 * 16 + 8) * 3;
    check(rgb.get(center) > 200 && rgb.get(center + 1) < 40 && rgb.get(center + 2) < 40,
      "rendered triangle did not survive wire conversion");
    ids.remove("50");
    reject(() -> SensorkitCameraAdapter.decode(wire, model, ids));
    ids.set("50", "front_camera");
    var packed = SensorWireCodec.decodePackedFrameMessage(MessagePackFrame.unpack(wire).unwrap());
    packed.stride = Int64.ofInt(1);
    reject(() -> SensorkitCameraAdapter.decode(MessagePackFrame.pack(SensorWireCodec.encodePackedFrameMessage(packed)),
      model,
      ids));
    final modelPath = prefix + "/inference/tests/fixtures/detector.onnx";
    final detector = ObjectDetectorPipeline("spike",
      "detector",
      "front_camera",
      "fixture",
      modelPath,
      InferenceSession.modelDigest(modelPath));
    final host = PerceptionHost([detector]);
    host.submit(frame);
    var found = false;
    for (_ in 0...500) {
      final observations = host.poll();
      if (observations.length > 0) {
        check(observations[0].detections.length == 1 && observations[0].sourceClockId == "sensorkit.sim",
          "detector result lost provenance");
        found = true;
        break;
      }
      std.time.Clock.sleep(0.005);
    }
    final sourcePixels = SensorWireCodec.decodePackedFrameMessage(MessagePackFrame.unpack(wire).unwrap()).data;
    final widePixels = Bytes.alloc(640 * 480 * 4);
    for (y in 0...480) {
      for (x in 0...640) {
        final source = (((y * 16 / 480).toInt() * 16) + (x * 16 / 640).toInt()) * 4;
        final target = (y * 640 + x) * 4;
        for (channel in 0...4) widePixels.set(target + channel, sourcePixels.get(source + channel));
      }
    }
    packed = SensorWireCodec.decodePackedFrameMessage(MessagePackFrame.unpack(wire).unwrap());
    packed.width = Int64.ofInt(640);
    packed.height = Int64.ofInt(480);
    packed.stride = Int64.ofInt(640 * 4);
    packed.sequence = Int64.ofInt(2);
    packed.data = widePixels;
    final wideWire = MessagePackFrame.pack(SensorWireCodec.encodePackedFrameMessage(packed));
    final begin = std.time.Clock.unixTime();
    final largeFrame = SensorkitCameraAdapter.decode(wideWire, model, ids);
    for (_ in 0...9) SensorkitCameraAdapter.decode(wideWire, model, ids);
    println('sensorkit_camera_haxe_decode_640x480_mean_ms=' + (std.time.Clock.unixTime() - begin) * 100.0);
    check(largeFrame.image != null && largeFrame.image.width == 640 && largeFrame.image.height == 480,
      "wide frame conversion failed");
    host.submit(largeFrame);
    var wideFound = false;
    for (_ in 0...500) {
      final observations = host.poll();
      if (observations.length > 0) {
        wideFound = true;
        break;
      }
      std.time.Clock.sleep(0.005);
    }
    host.dispose();
    check(found, "detector did not finish on rendered camera frame");
    check(wideFound, "detector did not finish on 640x480 camera frame");
    println("Sensorkit camera spike passed");
    return 1;
  }
}
