package materia.machine.actuator;

import materia.machine.actuator.Value.Values;

/**
 * Lumped three-phase surface-mounted PMSM model using sinusoidal per-phase RMS conventions.
 *
 * Current convention:
 * - Phase currents are per-phase sinusoidal RMS (A_rms).
 * - Peak sinusoidal phase current amplitude is sqrt(2) * I_rms (e.g. 15 A RMS = 21.21 A peak).
 * - Torque constant Kt = T / I_rms (N m / A_rms), per-phase RMS back-EMF constant Ke = Kt / 3
 *   (V_rms / (rad/s) mechanical), and Kv = 180 / (2 * pi * Kt) (rpm / V_phase_rms).
 *
 * Voltage model:
 * - Ideal linear SVM per-phase RMS ceiling is V_bus / sqrt(6).
 * - Includes temperature-scaled phase resistance (I * R(T)) and synchronous inductive
 *   reactance (polePairs * omega_m * L * I) in quadrature under I_d = 0 control.
 * - Field weakening (I_d < 0) is not modeled; voltage-limited speeds are base-speed ceilings.
 */
typedef MotorInput = {
  var busVoltageV:Value;
  /** Short-time phase current limit in sinusoidal RMS amps (peak amplitude = sqrt(2) * RMS). */
  var maxPhaseCurrentRmsA:Value;
  /** Stator outer diameter, mm. */
  var statorOuterDiameterMm:Value;
  /** Spinning rotor annulus outer diameter, mm (distinct from stator outer diameter). */
  var rotorOuterDiameterMm:Value;
  /** Spinning rotor annulus inner diameter, mm. */
  var rotorInnerDiameterMm:Value;
  /** Clear through-bore diameter of the motor assembly, mm. */
  var innerBoreMm:Value;
  /** Axial length of the motor assembly, mm. */
  var lengthMm:Value;
  /** Magnetic pole pairs (electrical angular speed = polePairs * mechanical angular speed). */
  var polePairs:Int;
  var turns:Int;
  var fluxPerTurnWb:Value;
  var wireLengthPerTurnM:Value;
  var wireAreaMm2:Value;
  /** Conductor resistivity at 20 C, ohm m (annealed copper IACS = 1.724e-8). */
  var copperResistivity20COhmM:Value;
  /** Conductor resistance temperature coefficient at 20 C, 1/K (copper = 0.00393). */
  var copperTempCoeffPerK:Value;
  /** Ambient / housing reference temperature, C. */
  var ambientTempC:Value;
  var inductancePerTurnSquaredH:Value;
  /** Effective density of the rotor annulus (electrical steel and magnets ~7500-7650 kg/m^3). */
  var rotorDensityKgM3:Value;
  var windingToHousingKPerW:Value;
  var thermalTimeConstantS:Value;
  var maxWindingRiseK:Value;
  var massKg:Value;
}

typedef MotorResult = {
  var input:MotorInput;
  var ktNmPerA:Value;
  var kvRpmPerV:Value;
  /** Per-phase resistance at 20 C, ohm. */
  var resistance20COhm:Value;
  /** Per-phase resistance at ambientTempC + maxWindingRiseK, ohm. */
  var hotResistanceOhm:Value;
  var inductanceH:Value;
  var ratedTorqueNm:Value;
  var peakTorqueNm:Value;
  /** Continuous phase current limit in sinusoidal RMS amps. */
  var ratedCurrentRmsA:Value;
  /** Peak sinusoidal phase current amplitude corresponding to maxPhaseCurrentRmsA, A_peak. */
  var peakPhaseCurrentAmplitudeA:Value;
  /** Winding RMS current density at continuous rated current, A/mm^2. */
  var ratedCurrentDensityAPerMm2:Value;
  /** Winding RMS current density at short-time peak current limit, A/mm^2. */
  var peakCurrentDensityAPerMm2:Value;
  var rotorMassKg:Value;
  var rotorInertiaKgM2:Value;
  /** Steady three-phase copper loss at ratedCurrentRmsA and steady winding temperature, W. */
  var ratedCopperLossW:Value;
  /** Overall motor envelope outer diameter = max(statorOuterDiameterMm, rotorOuterDiameterMm), mm. */
  var outerDiameterMm:Value;
}

class MotorModel {
  /** Standard annealed copper (100% IACS) resistivity at 20 C, ohm m. */
  public static inline final COPPER_RESISTIVITY_20C_OHM_M:Float = 1.724e-8;
  /** Standard annealed copper temperature coefficient of resistance at 20 C, 1/K. */
  public static inline final COPPER_TEMP_COEFF_PER_K:Float = 0.00393;

  /** Lumped PMSM relations: T = Kt I_rms, E_phase = (Kt/3) omega_m, R(T) = R_20 (1 + alpha (T - 20)),
   * L = L_turn N^2, P_cu = 3 I_rms^2 R(T), and annular rotor inertia J = m (ro^2 + ri^2) / 2.
   * See Hughes & Drury, Electric Motors and Drives, 5th ed., chapters 2 and 9. */
  public static function calculate(p:MotorInput):MotorResult {
    final statorOd = p.statorOuterDiameterMm.value;
    final rotorOd = p.rotorOuterDiameterMm.value;
    final rotorId = p.rotorInnerDiameterMm.value;
    final bore = p.innerBoreMm.value;
    final lenMm = p.lengthMm.value;
    final inrunner = rotorOd < statorOd;
    final outrunner = rotorId > statorOd;
    final ambScale = 1.0 + p.copperTempCoeffPerK.value * (p.ambientTempC.value - 20.0);
    final hotScale = 1.0 + p.copperTempCoeffPerK.value * (p.ambientTempC.value + p.maxWindingRiseK.value - 20.0);
    if (!(p.busVoltageV.value > 0 && Math.isFinite(p.busVoltageV.value)
      && p.maxPhaseCurrentRmsA.value > 0 && Math.isFinite(p.maxPhaseCurrentRmsA.value)
      && statorOd > 0 && rotorOd > rotorId && rotorId >= 0 && bore >= 0
      && bore <= rotorId && bore < statorOd && (inrunner || outrunner)
      && lenMm > 0 && p.polePairs > 0 && p.turns > 0
      && p.fluxPerTurnWb.value > 0 && p.wireLengthPerTurnM.value > 0
      && p.wireAreaMm2.value > 0 && p.copperResistivity20COhmM.value > 0
      && p.copperTempCoeffPerK.value >= 0 && Math.isFinite(p.ambientTempC.value)
      && ambScale > 0 && hotScale > 0
      && p.inductancePerTurnSquaredH.value >= 0 && p.rotorDensityKgM3.value > 0
      && p.windingToHousingKPerW.value > 0 && p.thermalTimeConstantS.value > 0
      && p.maxWindingRiseK.value > 0 && p.massKg.value > 0)) {
      throw "invalid motor input";
    }

    final ro = rotorOd / 2000.0;
    final ri = rotorId / 2000.0;
    final lengthM = lenMm / 1000.0;
    final rotorMass = p.rotorDensityKgM3.value * Math.PI * (ro * ro - ri * ri) * lengthM;
    if (rotorMass > p.massKg.value) throw "rotor mass exceeds total motor mass";

    final kt = p.turns * p.fluxPerTurnWb.value;
    final kv = 180.0 / (2.0 * Math.PI * kt);
    final r20 = p.copperResistivity20COhmM.value * p.turns * p.wireLengthPerTurnM.value / (p.wireAreaMm2.value * 1e-6);
    final rAmb = r20 * ambScale;
    final rHot = r20 * hotScale;
    final inductance = p.inductancePerTurnSquaredH.value * p.turns * p.turns;

    final iThermal = Math.sqrt(p.maxWindingRiseK.value / (3.0 * rHot * p.windingToHousingKPerW.value));
    final iRated = Math.min(p.maxPhaseCurrentRmsA.value, iThermal);
    // Exact steady-state copper loss with linear resistance-temperature feedback at iRated.
    final pAmb = 3.0 * iRated * iRated * rAmb;
    final beta = 3.0 * iRated * iRated * r20 * p.copperTempCoeffPerK.value * p.windingToHousingKPerW.value;
    final pCuRated = pAmb / (1.0 - beta);

    final ktVal = Values.derived(kt, [p.fluxPerTurnWb.basis]);
    final kvVal = Values.derived(kv, [p.fluxPerTurnWb.basis]);
    final r20Val = Values.derived(r20,
      [p.copperResistivity20COhmM.basis, p.wireLengthPerTurnM.basis, p.wireAreaMm2.basis]);
    final hotRVal = Values.derived(rHot, [
      r20Val.basis,
      p.copperTempCoeffPerK.basis,
      p.ambientTempC.basis,
      p.maxWindingRiseK.basis
    ]);
    final indVal = Values.derived(inductance, [p.inductancePerTurnSquaredH.basis]);
    final ratedIVal = Values.derived(iRated, [
      p.maxPhaseCurrentRmsA.basis,
      hotRVal.basis,
      p.windingToHousingKPerW.basis,
      p.maxWindingRiseK.basis
    ]);
    final peakAmpVal = Values.derived(Math.sqrt(2.0) * p.maxPhaseCurrentRmsA.value, [p.maxPhaseCurrentRmsA.basis]);
    final ratedJVal = Values.derived(iRated / p.wireAreaMm2.value, [ratedIVal.basis, p.wireAreaMm2.basis]);
    final peakJVal = Values.derived(p.maxPhaseCurrentRmsA.value / p.wireAreaMm2.value, [
      p.maxPhaseCurrentRmsA.basis,
      p.wireAreaMm2.basis
    ]);
    final ratedTVal = Values.derived(kt * iRated, [ktVal.basis, ratedIVal.basis]);
    final peakTVal = Values.derived(kt * p.maxPhaseCurrentRmsA.value, [ktVal.basis, p.maxPhaseCurrentRmsA.basis]);
    final rotorMassVal = Values.derived(rotorMass, [
      p.rotorDensityKgM3.basis,
      p.rotorOuterDiameterMm.basis,
      p.rotorInnerDiameterMm.basis,
      p.lengthMm.basis
    ]);
    final inertiaVal = Values.derived(rotorMass * (ro * ro + ri * ri) / 2.0, [
      rotorMassVal.basis,
      p.rotorOuterDiameterMm.basis,
      p.rotorInnerDiameterMm.basis
    ]);
    final pCuVal = Values.derived(pCuRated, [
      ratedIVal.basis,
      r20Val.basis,
      p.copperTempCoeffPerK.basis,
      p.ambientTempC.basis,
      p.windingToHousingKPerW.basis
    ]);
    final odVal = Values.make(Math.max(statorOd, rotorOd), Values.weakest([
      p.statorOuterDiameterMm.basis,
      p.rotorOuterDiameterMm.basis
    ]));

    return {
      input: p,
      ktNmPerA: ktVal,
      kvRpmPerV: kvVal,
      resistance20COhm: r20Val,
      hotResistanceOhm: hotRVal,
      inductanceH: indVal,
      ratedTorqueNm: ratedTVal,
      peakTorqueNm: peakTVal,
      ratedCurrentRmsA: ratedIVal,
      peakPhaseCurrentAmplitudeA: peakAmpVal,
      ratedCurrentDensityAPerMm2: ratedJVal,
      peakCurrentDensityAPerMm2: peakJVal,
      rotorMassKg: rotorMassVal,
      rotorInertiaKgM2: inertiaVal,
      ratedCopperLossW: pCuVal,
      outerDiameterMm: odVal
    };
  }

  /** Per-phase winding resistance at a given winding temperature, ohm. */
  public static function resistanceAtTemp(m:MotorResult, tempC:Float):Float {
    final scale = 1.0 + m.input.copperTempCoeffPerK.value * (tempC - 20.0);
    if (!(scale > 0)) throw "invalid winding temperature";
    return m.resistance20COhm.value * scale;
  }

  /** Required per-phase RMS voltage magnitude at signed motor torque and speed under I_d = 0 control:
   * V_phase = sqrt((Ke * |omega| +/- I * R)^2 + (polePairs * |omega| * L * I)^2),
   * with + for motoring and - for regenerating (opposite signs of torque and speed). */
  public static function phaseVoltageRms(m:MotorResult, motorTorqueNm:Float, motorSpeedRpm:Float,
      ?resistanceOhm:Float):Float {
    final r = resistanceOhm ?? m.hotResistanceOhm.value;
    final i = Math.abs(motorTorqueNm) / m.ktNmPerA.value;
    final omega = Math.abs(motorSpeedRpm) * 2.0 * Math.PI / 60.0;
    final ke = m.ktNmPerA.value / 3.0;
    final sign = (motorTorqueNm * motorSpeedRpm < 0) ? -1.0 : 1.0;
    final vq = ke * omega + sign * i * r;
    final vd = m.input.polePairs * omega * m.inductanceH.value * i;
    return Math.sqrt(vq * vq + vd * vd);
  }

  /** Maximum motoring base speed (rpm) at |torqueNm| under I_d = 0 control (no field weakening),
   * including both hot-winding resistive drop and synchronous inductive reactance. */
  public static function speedRpm(m:MotorResult, torqueNm:Float, ?resistanceOhm:Float):Float {
    final r = resistanceOhm ?? m.hotResistanceOhm.value;
    final vMax = m.input.busVoltageV.value / Math.sqrt(6.0);
    final i = Math.abs(torqueNm) / m.ktNmPerA.value;
    final ir = i * r;
    if (vMax <= ir) return 0.0;
    final ke = m.ktNmPerA.value / 3.0;
    final xlPerRad = m.input.polePairs * m.inductanceH.value * i;
    final denom = ke * ke + xlPerRad * xlPerRad;
    final disc = ke * ke * vMax * vMax + xlPerRad * xlPerRad * (vMax * vMax - ir * ir);
    final omega = (-ke * ir + Math.sqrt(Math.max(0.0, disc))) / denom;
    return Math.max(0.0, omega) * 60.0 / (2.0 * Math.PI);
  }
}
