package materia.machine.actuator;

import materia.machine.actuator.MotorModel.MotorResult;
import materia.machine.actuator.Value.Values;

/** How the motor and reducer share axial space inside the actuator housing. */
enum AxialLayout {
  /** Motor and reducer sit in series along the axis. */
  Stacked;
  /** Motor and reducer nest radially (one fits inside the other's bore). */
  Nested;
}

typedef ActuatorCandidate = {
  var motor:MotorResult;
  var reducer:ReducerCandidate;
  var outerDiameterMm:Value;
  var lengthMm:Value;
  var boreMm:Value;
  var axialLayout:AxialLayout;
  /** Axial length allocated to the holding brake, mm (0 when no brake is installed). */
  var brakeLengthMm:Value;
  /** Axial length allocated to housing end walls, bearings, encoders and drive electronics, mm. */
  var additionalLengthMm:Value;
  /** Includes housing, brake and other non-motor/reducer components, kg. */
  var additionalMassKg:Value;
  /** Declared motor-side thermal/mechanical operating rating at continuous torque; not a voltage prediction. */
  var motorRatedOperatingSpeedRpm:Value;
}

typedef SizingResult = {
  var ratedTorqueNm:Value;
  var peakTorqueNm:Value;
  var speedAtRatedRpm:Value;
  /** Electrical base-speed ceiling (I_d = 0, hot winding, resistive + inductive drop) at candidate rated torque. */
  var voltageLimitedSpeedAtRatedRpm:Value;
  var speedAtRequiredTorqueRpm:Value;
  var efficiency:Value;
  var reflectedInertiaKgM2:Value;
  var massKg:Value;
  var stackedLengthMm:Value;
  var dutyPeakRiseK:Value;
  var dutyRmsCurrentA:Value;
  var dutyPeakCurrentRmsA:Value;
  /** Peak net regenerative electrical power returned to the DC bus over the duty cycle, W (>= 0). */
  var dutyPeakRegenPowerW:Value;
  var failures:Array<String>;
}

class Sizing {
  /** Minimum ratio of PWM switching frequency to fundamental electrical frequency for FOC. */
  public static inline final MIN_PWM_TO_ELECTRICAL_RATIO:Float = 10.0;

  static function addFailure(failures:Array<String>, reason:String):Void {
    if (!failures.contains(reason)) failures.push(reason);
  }

  /**
   * Evaluates an actuator candidate against a joint specification.
   *
   * Duty-cycle physics:
   * - Signed torque and speed distinguish motoring (T * speed >= 0, motor torque = T / (ratio * eta))
   *   from regeneration (T * speed < 0, motor torque = T * eta / ratio, assuming reverse efficiency
   *   equals forward efficiency until a bidirectional efficiency map is supplied).
   * - Copper loss (3 * I^2 * R(T)) is always positive heating during both motoring and regeneration,
   *   while net electrical bus power P_bus = P_mech_motor + P_cu reverses sign during strong regen.
   * - Thermal rise solves the exact periodic first-order ODE with linear copper resistance scaling.
   */
  public static function evaluate(spec:JointSpec, c:ActuatorCandidate):SizingResult {
    final m = c.motor;
    final r = c.reducer;
    final ratio = r.ratio.value;
    final etaVal = r.efficiency(spec.ratedTorqueNm, spec.speedAtRatedRpm * ratio);
    final eta = etaVal.value;
    if (!(eta > 0 && eta <= 1)) throw "invalid efficiency";
    if (!(c.motorRatedOperatingSpeedRpm.value > 0 && Math.isFinite(c.motorRatedOperatingSpeedRpm.value)))
      throw "invalid rated operating speed";
    if (!(c.brakeLengthMm.value >= 0 && Math.isFinite(c.brakeLengthMm.value)
      && c.additionalLengthMm.value >= 0 && Math.isFinite(c.additionalLengthMm.value))) {
      throw "invalid candidate length";
    }

    final rated = Math.min(r.ratedTorqueNm.value, m.ratedTorqueNm.value * ratio * eta);
    final ratedVal = Values.derived(rated, [r.ratedTorqueNm.basis, m.ratedTorqueNm.basis, r.ratio.basis, etaVal.basis]);
    final peak = Math.min(r.peakTorqueNm.value, m.peakTorqueNm.value * ratio * eta);
    final peakVal = Values.derived(peak, [r.peakTorqueNm.basis, m.peakTorqueNm.basis, r.ratio.basis, etaVal.basis]);

    final voltageSpeed = MotorModel.speedRpm(m, rated / (ratio * eta)) / ratio;
    final voltageSpeedVal = Values.derived(voltageSpeed, [
      m.input.busVoltageV.basis, m.ktNmPerA.basis, m.hotResistanceOhm.basis, m.inductanceH.basis,
      ratedVal.basis, r.ratio.basis, etaVal.basis
    ]);
    final speed = Math.min(voltageSpeed, c.motorRatedOperatingSpeedRpm.value / ratio);
    final speedVal = Values.derived(speed, [voltageSpeedVal.basis, c.motorRatedOperatingSpeedRpm.basis, r.ratio.basis]);

    final reqVoltageSpeed = MotorModel.speedRpm(m, spec.ratedTorqueNm / (ratio * eta)) / ratio;
    final requiredSpeed = Math.min(reqVoltageSpeed, c.motorRatedOperatingSpeedRpm.value / ratio);
    final requiredSpeedVal = Values.derived(requiredSpeed, [
      m.input.busVoltageV.basis, m.ktNmPerA.basis, m.hotResistanceOhm.basis, m.inductanceH.basis,
      r.ratio.basis, etaVal.basis, c.motorRatedOperatingSpeedRpm.basis
    ]);

    final mass = m.input.massKg.value + r.massKg.value + c.additionalMassKg.value;
    final massVal = Values.derived(mass, [m.input.massKg.basis, r.massKg.basis, c.additionalMassKg.basis]);
    final inertia = (m.rotorInertiaKgM2.value + r.inertiaInputKgM2.value) * ratio * ratio;
    final inertiaVal = Values.derived(inertia, [m.rotorInertiaKgM2.basis, r.inertiaInputKgM2.basis, r.ratio.basis]);

    var stackedLen:Float;
    var radialNestOk = true;
    switch (c.axialLayout) {
      case Stacked:
        stackedLen = m.input.lengthMm.value + r.envelope.lengthMm.value + c.brakeLengthMm.value
          + c.additionalLengthMm.value;
      case Nested:
        stackedLen = Math.max(m.input.lengthMm.value,
          r.envelope.lengthMm.value) + c.brakeLengthMm.value + c.additionalLengthMm.value;
        radialNestOk = r.envelope.outerDiameterMm.value <= m.input.innerBoreMm.value
          || m.outerDiameterMm.value <= r.envelope.boreMm.value;
    }
    final stackedLenVal = Values.derived(stackedLen, [
      m.input.lengthMm.basis, r.envelope.lengthMm.basis, c.brakeLengthMm.basis, c.additionalLengthMm.basis
    ]);

    final failures:Array<String> = [];
    if (rated < spec.ratedTorqueNm) addFailure(failures, "rated torque");
    if (peak < spec.peakTorqueNm) addFailure(failures, "peak torque");
    if (r.shockTorqueNm.value < spec.shockTorqueNm) addFailure(failures, "shock torque");
    if (r.maxInputSpeedRpm == null) addFailure(failures, "reducer input speed rating unknown");
    else if (spec.maxSpeedRpm * ratio > r.maxInputSpeedRpm.value) addFailure(failures, "reducer input speed");
    if (requiredSpeed < spec.speedAtRatedRpm || MotorModel.speedRpm(m, 0) / ratio < spec.maxSpeedRpm)
      addFailure(failures, "speed voltage");

    if (c.outerDiameterMm.value > spec.maxOuterDiameterMm || c.lengthMm.value > spec.maxLengthMm
      || c.boreMm.value < spec.minBoreMm || c.boreMm.value >= c.outerDiameterMm.value
      || r.envelope.outerDiameterMm.value > c.outerDiameterMm.value || r.envelope.lengthMm.value > c.lengthMm.value
      || r.envelope.boreMm.value < c.boreMm.value || m.outerDiameterMm.value > c.outerDiameterMm.value
      || m.input.innerBoreMm.value < c.boreMm.value || m.input.lengthMm.value > c.lengthMm.value
      || !radialNestOk) {
      addFailure(failures, "envelope");
    }
    if (stackedLen > c.lengthMm.value) addFailure(failures, "axial stack");
    if (spec.brake && !(c.brakeLengthMm.value > 0)) addFailure(failures, "brake");

    if (mass > spec.massTargetKg) addFailure(failures, "mass");
    if (r.backlashArcmin.value > spec.maxBacklashArcmin) addFailure(failures, "backlash");
    if (r.torsionalStiffnessNmPerRad.value * Math.PI / 10800.0 < spec.minTorsionalStiffnessNmPerArcmin)
      addFailure(failures, "stiffness");
    if (m.input.busVoltageV.value > spec.busVoltageV || m.input.maxPhaseCurrentRmsA.value > spec.maxPhaseCurrentRmsA)
      addFailure(failures, "electrical limits");
    if (spec.pwmKhz > 0
      && m.input.polePairs * (spec.maxSpeedRpm * ratio) / 60.0 > spec.pwmKhz * 1000.0 / MIN_PWM_TO_ELECTRICAL_RATIO) {
      addFailure(failures, "pwm frequency");
    }

    if (spec.dutyProfile.length == 0) throw "empty duty profile";
    final r20 = m.resistance20COhm.value;
    final alpha = m.input.copperTempCoeffPerK.value;
    final tAmb = m.input.ambientTempC.value;
    final rAmb = MotorModel.resistanceAtTemp(m, tAmb);
    final rTh = m.input.windingToHousingKPerW.value;
    final tau = m.input.thermalTimeConstantS.value;
    final vMax = m.input.busVoltageV.value / Math.sqrt(6.0);

    var decay = 1.0;
    var offset = 0.0;
    var sumI2t = 0.0;
    var duration = 0.0;
    var dutyPeakCurrent = 0.0;
    final dutyEtaBases:Array<Basis> = [];
    final segTorque:Array<Float> = [];
    final segCurrent:Array<Float> = [];
    final segA:Array<Float> = [];
    final segB:Array<Float> = [];

    for (sample in spec.dutyProfile) {
      if (!(sample.durationS > 0)) throw "invalid duty duration";
      final eVal = r.efficiency(Math.abs(sample.torqueNm), Math.abs(sample.speedRpm) * ratio);
      final e = eVal.value;
      if (!(e > 0 && e <= 1)) throw "invalid efficiency";
      dutyEtaBases.push(eVal.basis);

      final isRegen = sample.torqueNm * sample.speedRpm < 0;
      final motorTorque = isRegen ? (sample.torqueNm * e / ratio) : (sample.torqueNm / (ratio * e));
      final current = Math.abs(motorTorque) / m.ktNmPerA.value;
      final motorSpeedRpm = sample.speedRpm * ratio;

      if (current > m.input.maxPhaseCurrentRmsA.value || current > spec.maxPhaseCurrentRmsA)
        addFailure(failures, "duty current");
      if (Math.abs(sample.torqueNm) > r.peakTorqueNm.value) addFailure(failures, "duty reducer peak torque");
      if (r.maxInputSpeedRpm != null && Math.abs(motorSpeedRpm) > r.maxInputSpeedRpm.value)
        addFailure(failures, "duty reducer input speed");
      if (spec.pwmKhz > 0
        && m.input.polePairs * Math.abs(motorSpeedRpm) / 60.0 > spec.pwmKhz * 1000.0 / MIN_PWM_TO_ELECTRICAL_RATIO) {
        addFailure(failures, "pwm frequency");
      }
      if (MotorModel.phaseVoltageRms(m, motorTorque, motorSpeedRpm) > vMax)
        addFailure(failures, "duty speed voltage");

      final beta = 3.0 * current * current * r20 * alpha * rTh;
      final gamma = (1.0 - beta) / tau;
      final u = 3.0 * current * current * rAmb * rTh / tau;
      var a:Float;
      var b:Float;
      if (Math.abs(gamma * sample.durationS) > 1e-9) {
        a = Math.exp(-gamma * sample.durationS);
        b = (u / gamma) * (1.0 - a);
      } else {
        a = 1.0 - gamma * sample.durationS;
        b = u * sample.durationS;
      }
      offset = offset * a + b;
      decay *= a;
      sumI2t += current * current * sample.durationS;
      duration += sample.durationS;
      if (current > dutyPeakCurrent) dutyPeakCurrent = current;

      segTorque.push(motorTorque);
      segCurrent.push(current);
      segA.push(a);
      segB.push(b);
    }

    var maxTemp:Float;
    var peakRegenW = 0.0;
    if (decay >= 1.0) {
      maxTemp = Math.POSITIVE_INFINITY;
      addFailure(failures, "duty thermal overrun");
      for (idx in 0...spec.dutyProfile.length) {
        final sample = spec.dutyProfile[idx];
        final mechW = segTorque[idx] * (sample.speedRpm * ratio * 2.0 * Math.PI / 60.0);
        final pCuAmb = 3.0 * segCurrent[idx] * segCurrent[idx] * rAmb;
        final busW = mechW + pCuAmb;
        if (busW < 0 && -busW > peakRegenW) peakRegenW = -busW;
      }
    } else {
      var temp = offset / (1.0 - decay);
      maxTemp = temp;
      for (idx in 0...spec.dutyProfile.length) {
        final sample = spec.dutyProfile[idx];
        final nextTemp = temp * segA[idx] + segB[idx];
        // Use the cooler endpoint of the segment for lower copper loss (conservative peak regen to bus).
        final rSeg = MotorModel.resistanceAtTemp(m, tAmb + Math.min(temp, nextTemp));
        final mechW = segTorque[idx] * (sample.speedRpm * ratio * 2.0 * Math.PI / 60.0);
        final pCuMin = 3.0 * segCurrent[idx] * segCurrent[idx] * rSeg;
        final busW = mechW + pCuMin;
        if (busW < 0 && -busW > peakRegenW) peakRegenW = -busW;
        temp = nextTemp;
        if (temp > maxTemp) maxTemp = temp;
      }
      if (maxTemp > m.input.maxWindingRiseK.value) addFailure(failures, "duty thermal overrun");
    }

    final dutyEtaBasis = Values.weakest(dutyEtaBases);
    final dutyCurrentBases = [r.ratio.basis, dutyEtaBasis, m.ktNmPerA.basis];
    final dutyRmsVal = Values.derived(Math.sqrt(sumI2t / duration), dutyCurrentBases);
    final dutyPeakIVal = Values.derived(dutyPeakCurrent, dutyCurrentBases);
    final dutyThermalBases = dutyCurrentBases.concat([
      m.resistance20COhm.basis, m.input.copperTempCoeffPerK.basis,
      m.input.ambientTempC.basis, m.input.windingToHousingKPerW.basis, m.input.thermalTimeConstantS.basis
    ]);
    final dutyPeakRiseVal = Values.derived(maxTemp, dutyThermalBases);
    final dutyRegenVal = Values.derived(peakRegenW, dutyThermalBases);

    return {
      ratedTorqueNm: ratedVal,
      peakTorqueNm: peakVal,
      speedAtRatedRpm: speedVal,
      voltageLimitedSpeedAtRatedRpm: voltageSpeedVal,
      speedAtRequiredTorqueRpm: requiredSpeedVal,
      efficiency: etaVal,
      reflectedInertiaKgM2: inertiaVal,
      massKg: massVal,
      stackedLengthMm: stackedLenVal,
      dutyPeakRiseK: dutyPeakRiseVal,
      dutyRmsCurrentA: dutyRmsVal,
      dutyPeakCurrentRmsA: dutyPeakIVal,
      dutyPeakRegenPowerW: dutyRegenVal,
      failures: failures
    };
  }
}
