package robotd;

import haxeon.platform.interop.TransportInterop;
import materia.robot.core.RobotEventRing;
import materia.robot.core.RobotSensorFrames;
import materia.robot.protocol.CameraFrame;
import materia.robot.protocol.Fault;
import materia.robot.protocol.ImageDetectionObservationMsg;
import materia.robot.protocol.PixelFormat;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.RobotProtocol;
import materia.robot.protocol.RobotStateMsg;
import materia.robot.protocol.SensorFrameMsg;
import materia.robot.runtime.RobotSnapshot;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import robotd.OutboundScheduler.OutboundPolicy;
import std.Int64;
import std.wire.MessagePack;

/** Snapshot publishing, perception polling, local behavior updates, and outbound framing for `RobotServer`. */
class RobotServerTelemetry {
  internal static function pollPerception(s:RobotServer):Void {
    if (s.perception == null) return;
    for (observation in s.perception.poll()) {
      final streamId = "inference/" + observation.pipelineId;
      s.inferenceSequences.set(streamId,
        materia.robot.protocol.StreamSequenceMsg(streamId, "inference", observation.sequence,
        observation.sourceClockId));
      final consumers = s.perceptionConsumers.get(observation.pipelineId);
      if (consumers == null) continue;
      final event = s.producedEvents.publish(observation);
      if (consumers.contains("local")) {
        final local = s.hostedRobot.publishObservation(observation);
        s.behaviorRunner?.offerEvent(local);
      }
      if (!consumers.contains("worldd")) continue;
      final ordinal = RobotEventRing.ordinalOf(event);
      final message = ImageDetectionObservationMsg.fromObservation(Int64.ofInt(s.robotId), ordinal, observation);
      if (s.client != null && s.helloComplete) offerObservation(s, s.client, message);
      for (observer in s.observers.copy()) {
        if (s.observerHello.get(observer.rawValue) == true) {
          offerObservation(s,
            observer,
            message);
        }
      }
    }
  }

  static function offerObservation(s:RobotServer, target:TransportHandle, value:ImageDetectionObservationMsg):Void {
    final scheduler = s.outbound.get(target.rawValue);
    if (scheduler == null || !scheduler.shouldOffer(OutboundFamily.Observation,
      value.producerId,
      value.ordinal,
      NativeKit.nk_time_now_ns())) {
      return;
    }
    final targetSession = target == s.client ? s.sessionId : s.observerSessions.get(target.rawValue);
    if (targetSession == null) return;
    scheduler.offer(OutboundFamily.Observation,
      value.producerId,
      value.ordinal,
      RobotProtocol.imageDetectionObservation(value, targetSession));
  }

  internal static function publishSnapshot(s:RobotServer, forceSend:Bool):Void {
    final snapshot = s.runtime.snapshot().withRobotId(Int64.ofInt(s.robotId));
    s.snapshots.publish(snapshot);
    final latest = s.snapshots.latest();
    if (latest == null) return;
    if (s.perception != null) {
      for (sensor in RobotSensorFrames.fromRuntimeSnapshot(latest)) {
        if (sensor.image == null) continue;
        final last = s.perceptionSequences.get(sensor.sensorId);
        if (last != null && Int64.compare(sensor.sequence, last) == 0) continue;
        s.perceptionSequences.set(sensor.sensorId, sensor.sequence);
        s.perception.submit(sensor);
      }
    }
    applyBehavior(s, latest);
    if (!forceSend && Int64.compare(latest.sequence, s.lastPublishedSnapshotSequence) <= 0) return;
    s.lastPublishedSnapshotSequence = latest.sequence;
    if (s.helloComplete && s.client != null && (forceSend || Int64.compare(latest.sequence,
      s.lastSentSnapshotSequence) > 0)) {
      s.lastSentSnapshotSequence = latest.sequence;
      s.sendState(latest);
    }
    for (observer in s.observers.copy()) {
      final key = observer.rawValue;
      final observerSession = s.observerSessions.get(key);
      if (s.observerHello.get(key) == true && observerSession != null) s.sendStateTo(observer, observerSession, latest);
    }
  }

  static function applyBehavior(s:RobotServer, snapshot:RobotSnapshot):Void {
    final runner = s.behaviorRunner;
    if (runner == null || switch s.controlOwner {
      case LocalBehavior:
        false;
      case _:
        true;
    }) {
      return;
    }
    final intent = runner.update(snapshot, NativeKit.nk_time_now_ns());
    if (intent == null) {
      stopBehavior(s);
      return;
    }
    if (intent.joint < 0 || intent.joint >= s.blueprint.jointCount || intent.mode != 1) {
      stopBehavior(s);
      return;
    }
    var positions:Array<Float>;
    if (s.behaviorPositions == null) {
      positions = snapshot.q.toArray();
      s.behaviorPositions = positions;
    } else {
      positions = s.behaviorPositions;
    }
    for (index in 0...positions.length) {
      if (index != intent.joint && index < snapshot.q.length) positions[index] = snapshot.q.get(index);
    }
    positions[intent.joint] = intent.target;
    s.runtime.submitPositions64(positions, RobotServerCommands.nextRuntimeSequence(s), snapshot.sourceTimestampNs);
    s.behaviorStopped = false;
  }

  static function stopBehavior(s:RobotServer):Void {
    if (s.behaviorStopped) return;
    s.runtime.submitStop64(RobotServerCommands.nextRuntimeSequence(s), false);
    s.behaviorStopped = true;
  }

  internal static function sendState(s:RobotServer, snapshot:RobotSnapshot):Void {
    s.sendStateTo(s.client, s.sessionId, snapshot);
  }

  internal static function sendStateTo(s:RobotServer, target:Null<TransportHandle>, targetSession:Int64,
      snapshot:RobotSnapshot):Void {
    if (target == null) return;
    final message = RobotStateMsg({
      robotId: snapshot.robotId,
      sequence: snapshot.sequence,
      sourceTimestampNs: snapshot.sourceTimestampNs,
      q: snapshot.q.toArray(),
      dq: snapshot.dq.toArray(),
      effort: snapshot.effort.toArray(),
      mode: snapshot.mode,
      fault: snapshot.faultCode,
      receivedTimestampNs: snapshot.receivedTimestampNs,
      safety: snapshot.safety,
      trajectoryQueueDepth: snapshot.trajectoryQueueDepth,
      trajectoryActive: snapshot.trajectoryActive,
      trajectoryTimeNs: snapshot.trajectoryTimeNs,
      trajectoryDurationNs: snapshot.trajectoryDurationNs,
      trajectoryTag: snapshot.trajectoryTag,
      trajectoryTagTimeNs: snapshot.trajectoryTagTimeNs,
      sessionState: snapshot.sessionState,
      activePlanId: snapshot.activePlanId,
      committedUntilNs: snapshot.committedUntilNs,
      queueEndTimeNs: snapshot.queueEndTimeNs,
      streamSequences: [for (sensor in snapshot.sensors.toArray())
        materia.robot.protocol.StreamSequenceMsg(sensor.sensorId,
        sensor.kind,
        sensor.sequence,
        sensor.sourceClockId)]
    });
    for (sequence in s.inferenceSequences) message.streamSequences.push(sequence);
    s.sendTo(target,
      targetSession,
      RobotProtocol.state(message, targetSession, snapshot.sequence, snapshot.sourceTimestampNs));
    final scheduler = s.outbound.get(target.rawValue);
    if (scheduler == null) return;
    for (sensor in RobotSensorFrames.fromRuntimeSnapshot(snapshot)) {
      if (target == s.client && !materia.robot.streams.SensorStreamSample.smallControlFrame(sensor)) continue;
      final family = sensor.image == null ? OutboundFamily.Sensor : OutboundFamily.Camera;
      if (!scheduler.shouldOffer(family, sensor.sensorId, sensor.sequence, NativeKit.nk_time_now_ns())) continue;
      if (sensor.image != null) {
        final image = sensor.image;
        final format = switch image.encoding {
          case "rgb8":
            PixelFormat.RGB8;
          case "depth32f":
            PixelFormat.Depth32F;
          case "jpeg":
            PixelFormat.JPEG;
          case _:
            throw 'Unsupported camera image encoding "${image.encoding}"';
        };
        final camera = CameraFrame({
          robotId: snapshot.robotId,
          sensorId: sensor.sensorId,
          kind: sensor.kind,
          frameId: sensor.frameId,
          sequence: sensor.sequence,
          sourceTimestampNs: sensor.sourceTimestampNs,
          receivedTimestampNs: sensor.receivedTimestampNs,
          width: image.width,
          height: image.height,
          format: format,
          linkId: sensor.linkId,
          mountPosition: sensor.mountPosition.toArray(),
          mountRotation: sensor.mountRotation.toArray(),
          sourceClockId: sensor.sourceClockId,
          receivedClockId: sensor.receivedClockId
        });
        scheduler.offer(OutboundFamily.Camera,
          sensor.sensorId,
          sensor.sequence,
          RobotProtocol.cameraFrame(camera, image.bytes(), targetSession, sensor.sequence, sensor.sourceTimestampNs));
      } else {
        scheduler.offer(OutboundFamily.Sensor,
          sensor.sensorId,
          sensor.sequence,
          RobotProtocol.sensorFrame(SensorFrameMsg({
            robotId: snapshot.robotId,
            sensorId: sensor.sensorId,
            kind: sensor.kind,
            frameId: sensor.frameId,
            sequence: sensor.sequence,
            sourceTimestampNs: sensor.sourceTimestampNs,
            receivedTimestampNs: sensor.receivedTimestampNs,
            values: sensor.values.toArray(),
            linkId: sensor.linkId,
            mountPosition: sensor.mountPosition.toArray(),
            mountRotation: sensor.mountRotation.toArray()
          }),
          targetSession,
          sensor.sequence,
          sensor.sourceTimestampNs));
      }
    }
  }

  internal static function sendFault(s:RobotServer, code:Int, message:String, fatal:Bool):Void {
    final fault = Fault(Int64.ofInt(s.robotId), code, message, fatal);
    s.send(RobotFrame(RobotMessageType.Fault, MessagePack.encode(fault), 0, null, s.sessionId));
  }

  internal static function send(s:RobotServer, frame:RobotFrame):Void {
    final currentClient = s.client;
    if (currentClient == null) return;
    s.sendTo(currentClient, s.sessionId, frame);
  }

  internal static function sendTo(s:RobotServer, target:Null<TransportHandle>, _targetSession:Int64,
      frame:RobotFrame):Void {
    if (target == null) return;
    if (OutboundPolicy.family(frame.messageType)
      != OutboundFamily.Essential) {
      throw "bulk RKF1 frames must use the outbound scheduler";
    }
    try {
      TransportInterop.send(target, frame.encode());
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: send failed: ${error.message}\n');
      if (s.client != null && s.client.rawValue == target.rawValue) s.closeClient(target);
      else s.closeObserver(target);
    }
  }

  internal static function flushBulk(s:RobotServer):Void {
    final currentClient = s.client;
    if (currentClient != null && s.helloComplete) flushTo(s, currentClient, s.sessionId);
    for (observer in s.observers.copy()) {
      final key = observer.rawValue;
      final observerSession = s.observerSessions.get(key);
      if (s.observerHello.get(key) == true && observerSession != null) flushTo(s, observer, observerSession);
    }
  }

  static function flushTo(s:RobotServer, target:TransportHandle, targetSession:Int64):Void {
    final scheduler = s.outbound.get(target.rawValue);
    if (scheduler == null) return;
    try {
      if (!scheduler.flush()) {
        if (s.client != null && s.client.rawValue == target.rawValue) s.closeClient(target);
        else s.closeObserver(target);
        return;
      }
      scheduler.logDrops(NativeKit.nk_time_now_ns(), targetSession);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: scheduled send failed: ${error.message}\n');
      if (s.client != null && s.client.rawValue == target.rawValue) s.closeClient(target);
      else s.closeObserver(target);
    }
  }
}
