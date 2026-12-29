package materia.robot.manipulation;

/**
 * SI observations of the actual identified screw relative to its threaded
 * member. Angle is unwrapped and positive in the tightening direction; advance
 * is positive inward. Feed stroke is not a substitute for screw advance.
 * All channels are required by this clamp-retention acceptance profile.
 */
typedef FasteningObservation = {
  sourceClock:String,
  fastenerId:String,
  timeSeconds:Float,
  present:Bool,
  /**
   * The existing actuator owner confirms zero drive is applied. Rest alone
   * cannot establish this, for example when a driven spindle is stalled.
   */
  driveStopped:Bool,
  angleRad:Float,
  advanceM:Float,
  angularSpeedRadps:Float,
  axialSpeedMps:Float,
  torqueNm:Float,
  clampForceN:Float
};
