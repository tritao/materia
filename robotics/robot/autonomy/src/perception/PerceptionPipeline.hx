package materia.robot.perception;

import materia.robot.streams.ImageDetectionObservation;

import materia.robot.core.SensorFrame;

interface PerceptionPipeline extends std.Disposable {
  function id():String;
  function sensorId():String;
  function submit(frame:SensorFrame):Void;
  function poll():Array<ImageDetectionObservation>;
}
