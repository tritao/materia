package materia.robot.perception;

import materia.robot.core.SensorFrame;

/** Converts transport-neutral sensor observations into semantic values. */
interface Perception {
  function observe(frames:Array<SensorFrame>):PerceptionSnapshot;
}
