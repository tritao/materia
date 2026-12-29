package materia.robot.core;

import materia.robot.streams.ImageDetectionObservation;

/** Bounded, per-robot event stream. Ordinals are local to one robot. */
enum RobotEvent {
  Observation(ordinal:Int64, value:ImageDetectionObservation);
  Overflow(ordinal:Int64, count:Int);
}
