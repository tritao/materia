package materia.motion.program;

import materia.motion.event.EventValue;

/** Serializable condition used by a WaitInput barrier. */
enum InputPredicate {
  Equals(value:EventValue);
}
