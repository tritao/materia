package materia.process.session;

/** A part frame, from observed dynamics or explicit Kinematic replay. Metres,
 * xyzw quaternion; geometry consumers do not own or step the source. */
interface StockPoseSource {
  function pose():{position:Array<Float>, rotation:Array<Float>};
}
