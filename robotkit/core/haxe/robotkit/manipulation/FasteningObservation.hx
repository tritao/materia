package robotkit.manipulation;

/** SI observations of the actual identified screw relative to its threaded
 * member. Angle is unwrapped and positive in the tightening direction; advance
 * is positive inward. Feed stroke is not a substitute for screw advance.
 * All channels are required by this clamp-retention acceptance profile.
 */
typedef FasteningObservation = {
  sourceClock:String, fastenerId:String, timeSeconds:Float, present:Bool,
  angleRad:Float, advanceM:Float, angularSpeedRadps:Float, axialSpeedMps:Float,
  torqueNm:Float, clampForceN:Float
};
