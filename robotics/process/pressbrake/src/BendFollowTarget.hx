package materia.process.pressbrake;

import spatialkit.Transform3;

/** Tool target in the arm's base frame, derived from measured ram travel in millimetres. */
interface BendFollowTarget {
  function atRamPosition(ramPositionMm:Float):Transform3;
}
