package tests;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import robotd.OutboundFamily;
import robotd.OutboundScheduler.OutboundScheduler;
import robotkit.protocol.Hello;
import robotkit.protocol.RobotFrame;
import robotkit.protocol.RobotFrame.RobotFrameStream;
import robotkit.protocol.RobotMessageType;
import robotkit.protocol.RobotProtocol;
import robotkit.protocol.StreamSubscription;
import std.Int64;
import std.bytes.Bytes;

/** Exercises real NativeKit queue/transport behavior with a bounded dispatch step. */
class OutboundSchedulerIntegration {
  public static function run(port:Int):Void {
    var runtime = Runtime.start();
    var listener = TransportInterop.listen(port + 1);
    var accepted:Null<TransportHandle> = null;
    var subscription = runtime.events.listen((value:PlatformEvent) -> {
      switch value {
        case Raw(kind, source, _, _, _, _, data):
          if (kind == EventKind.TransportAccepted && source.rawValue
            == listener.borrow().rawValue) {
            accepted = new TransportHandle(data.getInt32(4));
          }
        case _:
          return;
      }
    });
    var client = TransportInterop.connect("127.0.0.1", port + 1);
    var failure:Null<Exception> = null;
    try {
      var deadline = std.time.Clock.unixTime() + 5.0;
      while (accepted == null && std.time.Clock.unixTime() < deadline) {
        if (!runtime.events.poll()) runtime.events.wait(0.01);
      }
      var server = accepted;
      if (server == null) throw "scheduler test TCP accept timed out";
      var scheduler = new OutboundScheduler(server, 256);
      var oldVersion = new Hello(1, "old-client", "robotkit-v1", "observer");
      var unsupportedRejected = false;
      try RobotProtocol.decodeHello(RobotProtocol.hello(oldVersion)) catch (_:Exception) unsupportedRejected = true;
      if (!unsupportedRejected) throw "old protocol version was accepted";
      scheduler.configure([]);
      if (!scheduler.shouldOffer(OutboundFamily.Camera,
        "default", Int64.ofInt(1), Int64.ofInt(0))) {
        throw "default subscriptions lost camera family";
      }
      scheduler.configure([new StreamSubscription("sensor", 2.0)]);
      scheduler.configure([new StreamSubscription("future_family", 1.0), new StreamSubscription("sensor", 2.0)]);
      if (!scheduler.subscribed(OutboundFamily.Sensor) || scheduler.subscribed(OutboundFamily.Camera))
        throw "unknown future subscription family changed known subscriptions";
      var invalidRate = false;
      try scheduler.configure([new StreamSubscription("camera",
        1.0), new StreamSubscription("sensor", -1.0)]) catch (_:Exception) invalidRate = true;
      if (!invalidRate || !scheduler.subscribed(OutboundFamily.Sensor) || scheduler.subscribed(OutboundFamily.Camera))
        throw "invalid subscription partially replaced active configuration";
      if (scheduler.shouldOffer(OutboundFamily.Camera, "filtered", Int64.ofInt(1),
        Int64.ofInt(0)) || !scheduler.subscribed(OutboundFamily.Essential)) {
        throw "subscription filtering failed";
      }
      if (!scheduler.shouldOffer(OutboundFamily.Sensor,
        "rate", Int64.ofInt(1), Int64.ofInt(0)) || scheduler.shouldOffer(OutboundFamily.Sensor,
        "rate",
        Int64.ofInt(2),
        Int64.ofInt(250000000)) || !scheduler.shouldOffer(OutboundFamily.Sensor,
        "rate",
        Int64.ofInt(3),
        Int64.ofInt(500000000))) {
        throw "per-key subscription rate limiting failed";
      }
      if (!scheduler.shouldOffer(OutboundFamily.Sensor,
        "other", Int64.ofInt(1), Int64.ofInt(250000000))) {
        throw "rate limit was shared across sensor keys";
      }
      scheduler.configure([new StreamSubscription("sensor", 15.0)]);
      var delivered = 0;
      for (index in 0...100) {
        if (scheduler.shouldOffer(OutboundFamily.Sensor,
          "jitter",
          Int64.ofInt(index + 1),
          Int64.fromFloat(index * 10000000.0 + (index % 3) * 1000000.0))) {
          delivered++;
        }
      }
      if (delivered < 14 || delivered > 16) throw '15 Hz pacing drifted under jitter: delivered=$delivered';
      scheduler.configure([new StreamSubscription("camera", 1.0)]);
      if (!scheduler.shouldOffer(OutboundFamily.Camera,
        "paced", Int64.ofInt(1), Int64.ofInt(0))) {
        throw "initial paced frame was rejected";
      }
      scheduler.offer(OutboundFamily.Camera, "paced", Int64.ofInt(1), frame("paced1"));
      if (!scheduler.flush(1) || receiveOne(client.borrow(),
        new RobotFrameStream(), runtime) != "paced1") {
        throw "initial paced frame was not delivered";
      }
      if (!scheduler.shouldOffer(OutboundFamily.Camera,
        "paced", Int64.ofInt(2), Int64.ofInt(1000000000))) {
        throw "next paced frame was rejected";
      }
      scheduler.offer(OutboundFamily.Camera, "paced", Int64.ofInt(2), frame("paced2"));
      if (!scheduler.flush(1)) throw "rate-limited flush failed";
      var quietUntil = std.time.Clock.unixTime() + 0.1;
      while (std.time.Clock.unixTime() < quietUntil) {
        if (TransportInterop.receive(client.borrow()).length
          > 0) {
          throw "per-key rate limit delivered frames too quickly";
        }
        runtime.events.wait(0.01);
      }
      scheduler.configure([new StreamSubscription("sensor")]);
      scheduler.configure([]);
      var capabilities = robotd.OutboundScheduler.OutboundPolicy.capabilities();
      if (!capabilities.contains("essential") || !capabilities.contains("sensor") || !capabilities.contains("camera")
        || !capabilities.contains("observation")) {
        throw "server capabilities omit an emitted family";
      }
      var stream = new RobotFrameStream();
      scheduler.offer(OutboundFamily.Camera, "a", Int64.ofInt(1), frame("a1"));
      scheduler.offer(OutboundFamily.Camera, "b", Int64.ofInt(1), frame("b1"));
      scheduler.offer(OutboundFamily.Camera, "a", Int64.ofInt(2), frame("a2"));
      scheduler.offer(OutboundFamily.Camera, "a", Int64.ofInt(2), frame("duplicate"));
      if (scheduler.dropCount(OutboundFamily.Camera) != 1) throw "latest-wins replacement did not count one drop";
      if (!scheduler.flush(1)) throw "first scheduler send failed";
      var first = receiveOne(client.borrow(), stream, runtime);
      if (first != "a2") throw 'latest-wins sent $first instead of a2';
      scheduler.offer(OutboundFamily.Camera, "a", Int64.ofInt(3), frame("a3"));
      if (!scheduler.flush(1)) throw "second scheduler send failed";
      var second = receiveOne(client.borrow(), stream, runtime);
      if (second != "b1") throw 'round-robin sent $second instead of b1';
      if (!scheduler.flush(1)) throw "third scheduler send failed";
      var third = receiveOne(client.borrow(), stream, runtime);
      if (third != "a3") throw 'round-robin sent $third instead of a3';
      var numeric = new RobotFrame(RobotMessageType.SensorFrame, Bytes.ofString("imu1"));
      scheduler.offer(OutboundFamily.Sensor, "imu", Int64.ofInt(1), numeric);
      scheduler.offer(OutboundFamily.Sensor, "imu", Int64.ofInt(1), numeric);
      if (!scheduler.flush(1) || receiveOne(client.borrow(),
        stream, runtime) != "imu1") {
        throw "numeric sensor sequence was not sent exactly once";
      }
      if (scheduler.dropCount(OutboundFamily.Sensor) != 0) throw "camera drop affected numeric sensor counter";
      scheduler.configure([new StreamSubscription("observation")]);
      var observationFrame = new RobotFrame(RobotMessageType.ImageDetectionObservation, Bytes.ofString("detection"));
      scheduler.offer(OutboundFamily.Observation, "front", Int64.ofInt(1), observationFrame);
      scheduler.offer(OutboundFamily.Observation, "front", Int64.ofInt(2), observationFrame);
      if (scheduler.dropCount(OutboundFamily.Observation) != 1 || !scheduler.flush(1) || receiveOne(client.borrow(),
        stream,
        runtime) != "detection") {
        throw "per-producer observation latest-wins delivery failed";
      }
      var oversized = new RobotFrame(RobotMessageType.CameraFrame, Bytes.alloc(4 * 1024 * 1024));
      scheduler.offer(OutboundFamily.Camera, "blocked", Int64.ofInt(1), oversized);
      if (!scheduler.flush(1)) throw "over-budget bulk frame failed the connection";
      if (scheduler.dropCount(OutboundFamily.Camera) != 2) throw "oversized bulk frame was not dropped and counted";
      scheduler.offer(OutboundFamily.Camera, "blocked", Int64.ofInt(2), oversized);
      if (!scheduler.flush(1) || scheduler.dropCount(OutboundFamily.Camera)
        != 3) {
        throw "second oversized bulk frame was not dropped and counted";
      }
      scheduler.offer(OutboundFamily.Sensor, "imu", Int64.ofInt(0), numeric);
      if (!scheduler.flush(1) || receiveOne(client.borrow(),
        stream, runtime) != "imu1") {
        throw "sensor sequence reset did not resume delivery";
      }
      TransportInterop.send(server, new RobotFrame(RobotMessageType.RobotState, Bytes.ofString("essential")).encode());
      if (receiveOne(client.borrow(),
        stream, runtime) != "essential") {
        throw "essential frame was blocked by over-budget bulk traffic";
      }
      println("robotd outbound scheduler latest-wins and fairness passed");
    } catch (error:Exception) failure = error;
    subscription.dispose();
    client.close();
    var acceptedHandle = accepted;
    if (acceptedHandle != null) TransportInterop.close(acceptedHandle);
    listener.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  static function frame(value:String):RobotFrame {
    return new RobotFrame(RobotMessageType.CameraFrame, Bytes.ofString(value));
  }

  static function receiveOne(client:TransportHandle, stream:RobotFrameStream, runtime:Runtime):String {
    var deadline = std.time.Clock.unixTime() + 5.0;
    while (std.time.Clock.unixTime() < deadline) {
      var bytes = TransportInterop.receive(client);
      if (bytes.length > 0) {
        var frames = stream.push(bytes);
        if (frames.length > 0) return frames[0].payload.toString();
      }
      runtime.events.wait(0.01);
    }
    throw "scheduler frame was not received";
  }
}
