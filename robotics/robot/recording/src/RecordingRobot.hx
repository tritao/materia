package materia.robot.recording;

import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.StopMode;

/** Decorates any Robot and records its accepted target batches and observations. */
class RecordingRobot implements Robot implements std.Disposable {
  /** First logging failure; robot operations continue and callers can inspect this value. */
  public private(set) var recordingError:Null<String> = null;

  var lastRecordedFaultCode:Int = 0;
  var lastRecordedEventOrdinal:Int64 = std.Int64.ofInt(0);

  var streamRecording:materia.robot.streams.SensorStreamSubscription;

  public function new(public final source:Robot, public final recording:RobotRecordingSink) {
    if (source == null || recording == null) throw "RecordingRobot requires a source robot and recording sink";
    streamRecording = source.streams().subscribe("*", sample -> {
      final frame = sample.frame;
      if (frame != null) {
        final captured = frame;
        record(() -> recording.recordSensor(source.id(), captured));
      }
    });
  }

  public function id():RobotId return source.id();
  public function status():RobotStatus return source.status();
  public function description():RobotDescription return source.description();
  public function capabilities():RobotCapabilities return source.capabilities();

  public function snapshot():RobotSnapshot {
    captureEvents();
    final observation = source.snapshot();
    record(() -> recording.recordSnapshot(observation));
    if (observation.faultCode == 0) {
      lastRecordedFaultCode = 0;
    } else if (observation.faultCode != lastRecordedFaultCode) {
      final currentFault = source.fault();
      if (currentFault != null) {
        final faultValue = currentFault;
        record(() -> recording.recordFault(faultValue));
      }
      lastRecordedFaultCode = observation.faultCode;
    }
    return observation;
  }

  public function streams():materia.robot.streams.SensorStreams return source.streams();
  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> {
    captureEvents();
    return source.events(afterOrdinal, max);
  }

  function captureEvents():Void {
    var available:Array<RobotEvent>;
    do {
      available = source.events(lastRecordedEventOrdinal, 256);
      for (event in available) {
        lastRecordedEventOrdinal = RobotEventRing.ordinalOf(event);
        record(() -> recording.recordRobotEvent(source.id(), event));
      }
    } while (available.length == 256);
  }
  public function fault():Null<RobotFault> return source.fault();

  public function submit(command:RobotCommand):Void {
    source.submit(command);
    record(() -> recording.recordCommand(command, source.id()));
  }

  public function stop(mode:StopMode):Void source.stop(mode);
  public function resetSafety():Void source.resetSafety();

  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void source.setChangeListener(listener);

  public function close():Void {
    streamRecording.cancel();
    source.setChangeListener(null);
    source.close();
  }

  public function dispose():Void {
    close();
  }

  function record(action:() -> Void):Void {
    try action() catch (error:Exception) {
      if (recordingError == null) recordingError = '$error';
    }
  }
}
