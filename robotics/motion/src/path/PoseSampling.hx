package materia.motion.path;

/** Shared authored grid density for selection and retained execution. */
class PoseSampling {
  /**
    Pieces at most `resolution` long, a quarter radian of curvature apart and `angularResolution` radians of turning
    apart. `exactAffine` says the joints are an exact affine function of the pose (`AffineJointMap`): a straight piece
    that does not turn the tool is then a straight line in joint space too, however long, and one piece is all it needs.
   **/
  public static function pieces(primitive:PosePrimitive,
      resolution:Float,
      angularResolution:Float = 0.25,
      exactAffine:Bool = false):Int {
    if (primitive == null || !Math.isFinite(resolution) || resolution <= 0 || !Math.isFinite(angularResolution)
      || angularResolution <= 0) {
      throw "Pose sampling requires a primitive and positive finite resolution";
    }
    final length = primitive.length();
    var curvature = 0.0;
    var angularRate = 0.0;
    var turning = 0.0;
    final wire = primitive as? RuledPathPrimitive;
    if (exactAffine && wire != null && wire.stationsLinear()) return 1;
    for (at in [0.0, 0.5 * length, length]) {
      final derivatives = primitive.derivativesAt(at);
      final second = derivatives.linearSecond;
      final angular = derivatives.angular;
      curvature = Math.max(curvature, Math.sqrt(second[0] * second[0] + second[1] * second[1] + second[2] * second[2]));
      if (wire != null) {
        final stationSecond = wire.stationSecondAt(at);
        if (stationSecond == null || stationSecond.length != 6) throw "Ruled sampling needs both station derivatives";
        for (offset in [0, 3]) {
          curvature = Math.max(curvature,
            Math.sqrt(stationSecond[offset] * stationSecond[offset]
            + stationSecond[offset + 1] * stationSecond[offset + 1]
            + stationSecond[offset + 2] * stationSecond[offset + 2]));
        }
      }
      angularRate = Math.max(angularRate,
        Math.sqrt(angular[0] * angular[0] + angular[1] * angular[1] + angular[2] * angular[2]));
      for (value in derivatives.angular.concat(derivatives.angularSecond)) turning = Math.max(turning, Math.abs(value));
    }
    if (exactAffine && curvature == 0.0 && turning == 0.0) return 1;
    return Math.max(1,
      Math.max(Math.ceil(length * angularRate / angularResolution),
      Math.max(Math.ceil(length / resolution), Math.ceil(length * curvature / 0.25)))).toInt();
  }
}
