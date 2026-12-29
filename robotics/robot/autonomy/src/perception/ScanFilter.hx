package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.spatial.Pose2;

/**
 * Rewrites a sensor frame before perception reads it, given where its sensor stands in the
 * localization reference frame; `FrameAwarePerception` applies it to the frames it `applies` to.
 */
interface ScanFilter {
  function applies(frame:SensorFrame):Bool;
  function filter(frame:SensorFrame, referenceFromSensor:Pose2):SensorFrame;
}
