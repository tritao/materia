package motionkit.robot;

typedef SeatingForceConfig = {
  targetForceN:Float, toleranceN:Float, virtualMassKg:Float, dampingNsPerM:Float,
  maxSpeedMps:Float, maxAccelerationMps2:Float, settleSeconds:Float,
  timeoutSeconds:Float, restSpeedMps:Float
};

/** Immutable authored regulation policy. Travel belongs to the existing seating search. */
class SeatingForcePolicy {
  public final targetForceN:Float;
  public final toleranceN:Float;
  public final virtualMassKg:Float;
  public final dampingNsPerM:Float;
  public final maxSpeedMps:Float;
  public final maxAccelerationMps2:Float;
  public final settleSeconds:Float;
  public final timeoutSeconds:Float;
  public final restSpeedMps:Float;
  public function new(config:SeatingForceConfig) {
    if (config == null) throw "Seating force regulation needs an authored policy";
    for (value in [config.targetForceN,config.toleranceN,config.virtualMassKg,config.dampingNsPerM,
        config.maxSpeedMps,config.maxAccelerationMps2,config.settleSeconds,config.timeoutSeconds,config.restSpeedMps])
      if (!Math.isFinite(value) || value <= 0) throw "Seating force regulation needs finite positive parameters";
    if (config.toleranceN >= config.targetForceN || config.settleSeconds >= config.timeoutSeconds ||
        config.restSpeedMps > config.maxSpeedMps)
      throw "Seating force regulation needs a positive force band, bounded stable interval and rest speed";
    targetForceN = config.targetForceN; toleranceN = config.toleranceN;
    virtualMassKg = config.virtualMassKg; dampingNsPerM = config.dampingNsPerM;
    maxSpeedMps = config.maxSpeedMps; maxAccelerationMps2 = config.maxAccelerationMps2;
    settleSeconds = config.settleSeconds; timeoutSeconds = config.timeoutSeconds; restSpeedMps = config.restSpeedMps;
  }
  public function tuning(window:SeatingForceWindow, maxStepSeconds:Float):robotkit.manipulation.AxialAdmittance
    return new robotkit.manipulation.AxialAdmittance(virtualMassKg,dampingNsPerM,targetForceN,
      maxSpeedMps,maxAccelerationMps2,window.lowerM,window.upperM,maxStepSeconds);
}
