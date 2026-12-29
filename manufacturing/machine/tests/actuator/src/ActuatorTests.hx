import materia.machine.actuator.Basis;
import materia.machine.actuator.JointSpec;
import materia.machine.actuator.JointSpec.DutySample;
import materia.machine.actuator.MotorModel;
import materia.machine.actuator.MotorModel.MotorInput;
import materia.machine.actuator.MotorModel.MotorResult;
import materia.machine.actuator.PlaceholderReducer;
import materia.machine.actuator.ReducerCandidate;
import materia.machine.actuator.Sizing;
import materia.machine.actuator.Sizing.ActuatorCandidate;
import materia.machine.actuator.Value;
import materia.machine.actuator.Value.Values;

private typedef MotorInputOverrides = {
  ?basis:Basis,
  ?busVoltageV:Value,
  ?maxPhaseCurrentRmsA:Value,
  ?statorOuterDiameterMm:Value,
  ?rotorOuterDiameterMm:Value,
  ?rotorInnerDiameterMm:Value,
  ?innerBoreMm:Value,
  ?lengthMm:Value,
  ?polePairs:Int,
  ?turns:Int,
  ?fluxPerTurnWb:Value,
  ?wireLengthPerTurnM:Value,
  ?wireAreaMm2:Value,
  ?copperResistivity20COhmM:Value,
  ?copperTempCoeffPerK:Value,
  ?inductancePerTurnSquaredH:Value,
  ?windingToHousingKPerW:Value,
  ?massKg:Value
}

private typedef JointSpecOverrides = {
  ?ratedTorqueNm:Float,
  ?peakTorqueNm:Float,
  ?shockTorqueNm:Float,
  ?speedAtRatedRpm:Float,
  ?maxSpeedRpm:Float,
  ?dutyProfile:Array<DutySample>,
  ?maxLengthMm:Float,
  ?massTargetKg:Float,
  ?maxPhaseCurrentRmsA:Float,
  ?pwmKhz:Float,
  ?brake:Bool
}

class ActuatorTests {
  static var checks = 0;

  static function near(name:String, x:Float, y:Float, tolerance:Float):Void {
    checks++;
    if (!Math.isFinite(x) || Math.abs(x - y) > tolerance)
      throw '$name: $x != $y (tolerance $tolerance)';
  }

  static function yes(name:String, condition:Bool):Void {
    checks++;
    if (!condition) throw name;
  }

  static function basisEq(name:String, actual:Basis, expected:Basis):Void {
    checks++;
    if (actual != expected) throw '$name: basis $actual != $expected';
  }

  static function a(x:Float):Value return Values.make(x, Assumed);
  static function st(x:Float):Value return Values.make(x, Stated);
  static function ms(x:Float):Value return Values.make(x, Measured);

  static function strainWaveReducer(basis:Basis = Assumed,
      ?envelope:materia.machine.actuator.ReducerCandidate.ReducerEnvelope,
      ?maxInputSpeedRpm:Value, clearMaxInputSpeed:Bool = false):ReducerCandidate {
    inline function v(x:Float):Value return Values.make(x, basis);
    return {
      kind: "placeholder",
      ratio: v(100),
      efficiency: (t, s) -> v(0.85),
      torsionalStiffnessNmPerRad: v(12000),
      backlashArcmin: v(1),
      hysteresisArcmin: v(0.5),
      ratedTorqueNm: v(80),
      peakTorqueNm: v(160),
      shockTorqueNm: v(200),
      lifeHours: null,
      maxInputSpeedRpm: clearMaxInputSpeed ? null : (maxInputSpeedRpm ?? v(10000)),
      massKg: v(0.4),
      inertiaInputKgM2: v(0.00002),
      envelope: envelope ?? {outerDiameterMm: v(80), lengthMm: v(26), boreMm: v(18)},
      inputInterface: null,
      outputInterface: null,
      design: null,
      warnings: []
    };
  }

  static function planetaryReducer(ratio:Float, lengthMm:Float = 30, basis:Basis = Assumed):ReducerCandidate {
    inline function v(x:Float):Value return Values.make(x, basis);
    return {
      kind: "placeholder",
      ratio: v(ratio),
      efficiency: (t, s) -> v(0.95),
      torsionalStiffnessNmPerRad: v(12000),
      backlashArcmin: v(5),
      hysteresisArcmin: v(0),
      ratedTorqueNm: v(80),
      peakTorqueNm: v(160),
      shockTorqueNm: v(200),
      lifeHours: null,
      maxInputSpeedRpm: v(10000),
      massKg: v(0.4),
      inertiaInputKgM2: v(0.00002),
      envelope: {outerDiameterMm: v(80), lengthMm: v(lengthMm), boreMm: v(19)},
      inputInterface: null,
      outputInterface: null,
      design: null,
      warnings: []
    };
  }

  /** Physically realistic frameless inrunner motor for an 80 mm OD, 18 mm bore, 48 V module
   * using annealed copper (1.724e-8 ohm m at 20 C, alpha = 0.00393 / K) and steel+magnet rotor density. */
  static function erobMotorInput(?overrides:MotorInputOverrides):MotorInput {
    final basis = overrides?.basis ?? Assumed;
    inline function v(x:Float):Value return Values.make(x, basis);
    return {
      busVoltageV: overrides?.busVoltageV ?? v(48),
      maxPhaseCurrentRmsA: overrides?.maxPhaseCurrentRmsA ?? v(10),
      statorOuterDiameterMm: overrides?.statorOuterDiameterMm ?? v(74),
      rotorOuterDiameterMm: overrides?.rotorOuterDiameterMm ?? v(44),
      rotorInnerDiameterMm: overrides?.rotorInnerDiameterMm ?? v(18),
      innerBoreMm: overrides?.innerBoreMm ?? v(18),
      lengthMm: overrides?.lengthMm ?? v(20),
      polePairs: overrides?.polePairs ?? 7,
      turns: overrides?.turns ?? 10,
      fluxPerTurnWb: overrides?.fluxPerTurnWb ?? v(0.00825),
      wireLengthPerTurnM: overrides?.wireLengthPerTurnM ?? v(1.0),
      wireAreaMm2: overrides?.wireAreaMm2 ?? v(1.0),
      copperResistivity20COhmM: overrides?.copperResistivity20COhmM ?? v(MotorModel.COPPER_RESISTIVITY_20C_OHM_M),
      copperTempCoeffPerK: overrides?.copperTempCoeffPerK ?? v(MotorModel.COPPER_TEMP_COEFF_PER_K),
      ambientTempC: v(25),
      inductancePerTurnSquaredH: overrides?.inductancePerTurnSquaredH ?? v(1e-6),
      rotorDensityKgM3: v(7600),
      windingToHousingKPerW: overrides?.windingToHousingKPerW ?? v(5.8),
      thermalTimeConstantS: v(60),
      maxWindingRiseK: v(80),
      massKg: overrides?.massKg ?? v(0.4)
    };
  }

  static function erobSpec(?overrides:JointSpecOverrides):JointSpec return {
    ratedTorqueNm: overrides?.ratedTorqueNm ?? 31,
    peakTorqueNm: overrides?.peakTorqueNm ?? 70,
    shockTorqueNm: overrides?.shockTorqueNm ?? 143,
    speedAtRatedRpm: overrides?.speedAtRatedRpm ?? 30,
    maxSpeedRpm: overrides?.maxSpeedRpm ?? 30,
    dutyProfile: overrides?.dutyProfile ?? [DutySample(31, 10, 60)],
    outputBearingRadialLoadN: 0,
    outputBearingAxialLoadN: 0,
    outputBearingMomentNm: 0,
    maxOuterDiameterMm: 80,
    maxLengthMm: overrides?.maxLengthMm ?? 64.2,
    minBoreMm: 18,
    massTargetKg: overrides?.massTargetKg ?? 1.1,
    style: "Inline",
    mountPattern: "bench",
    maxBacklashArcmin: 5,
    minTorsionalStiffnessNmPerArcmin: 1,
    maxPositionErrorArcmin: 5,
    busVoltageV: 48,
    maxPhaseCurrentRmsA: overrides?.maxPhaseCurrentRmsA ?? 10,
    pwmKhz: overrides?.pwmKhz ?? 20,
    brake: overrides?.brake ?? true,
    outputEncoder: true,
    torqueSensing: false,
    ipRating: "unknown",
    reducerPreference: {kind: "Auto", options: null}
  };

  static function erobCandidate(m:MotorResult, r:ReducerCandidate, basis:Basis = Assumed, ?boreMm:Value,
      ?brakeLengthMm:Value, ?additionalMassKg:Value):ActuatorCandidate {
    inline function v(x:Float):Value return Values.make(x, basis);
    return {
      motor: m,
      reducer: r,
      outerDiameterMm: v(80),
      lengthMm: v(64.2),
      boreMm: boreMm ?? v(18),
      axialLayout: Stacked,
      brakeLengthMm: brakeLengthMm ?? v(10),
      additionalLengthMm: v(8),
      additionalMassKg: additionalMassKg ?? v(0.29),
      motorRatedOperatingSpeedRpm: v(3000)
    };
  }

  static function countOf(arr:Array<String>, target:String):Int {
    var n = 0;
    for (item in arr) {
      if (item == target) n++;
    }
    return n;
  }

  static function main() {
    // --- 1. Motor geometry & physical invariants ---
    final invalidOverlap = erobMotorInput({rotorOuterDiameterMm: a(74)}); // overlaps 74 mm stator
    var threw = false;
    try MotorModel.calculate(invalidOverlap) catch (_:Exception) threw = true;
    yes("overlapping rotor and stator rejected", threw);

    final invalidBore = erobMotorInput({innerBoreMm: a(20)}); // exceeds rotor inner diameter 18 mm
    threw = false;
    try MotorModel.calculate(invalidBore) catch (_:Exception) threw = true;
    yes("bore exceeding rotor ID rejected", threw);

    final invalidMass = erobMotorInput({massKg: a(0.15)}); // less than computed 0.1924 kg rotor mass
    threw = false;
    try MotorModel.calculate(invalidMass) catch (_:Exception) threw = true;
    yes("rotor mass exceeding total motor mass rejected", threw);

    // --- 2. Independent hand-computed motor values (real copper at 20 C and 105 C hot) ---
    // Kt = 10 * 0.00825 = 0.0825 N m/A_rms
    // Kv = 180 / (2 * pi * 0.0825) = 347.247148564 rpm / V_phase_rms
    // R_20 = 1.724e-8 * 10 * 1.0 / 1e-6 = 0.1724 ohm
    // R_hot (105 C) = 0.1724 * (1 + 0.00393 * 85) = 0.22999022 ohm
    // L = 1e-6 * 10^2 = 0.0001 H
    // I_rated = sqrt(80 / (3 * 0.22999022 * 5.8)) = 4.47111340087 A_rms
    // I_peak_amp = 10 * sqrt(2) = 14.1421356237 A_peak
    // rotorMass = 7600 * pi * (0.022^2 - 0.009^2) * 0.02 = 0.192441399588 kg
    // rotorInertia = 0.5 * 0.192441399588 * (0.022^2 + 0.009^2) = 5.43646953837e-5 kg m^2
    final p = erobMotorInput();
    final m = MotorModel.calculate(p);
    near("Kt", m.ktNmPerA.value, 0.0825, 1e-12);
    near("Kv", m.kvRpmPerV.value, 347.247148564, 1e-9);
    near("R at 20 C", m.resistance20COhm.value, 0.1724, 1e-12);
    near("R at 105 C hot", m.hotResistanceOhm.value, 0.22999022, 1e-9);
    near("L", m.inductanceH.value, 0.0001, 1e-12);
    near("rated current RMS", m.ratedCurrentRmsA.value, 4.47111340087, 1e-9);
    near("peak phase current amplitude", m.peakPhaseCurrentAmplitudeA.value, 14.1421356237, 1e-9);
    near("rated current density", m.ratedCurrentDensityAPerMm2.value, 4.47111340087, 1e-9);
    near("peak current density", m.peakCurrentDensityAPerMm2.value, 10.0, 1e-12);
    near("rated motor torque", m.ratedTorqueNm.value, 0.368866855572, 1e-9);
    near("peak motor torque", m.peakTorqueNm.value, 0.825, 1e-12);
    near("rated copper loss", m.ratedCopperLossW.value, 13.7931034483, 1e-9);
    near("rotor mass", m.rotorMassKg.value, 0.192441399588, 1e-11);
    near("rotor inertia", m.rotorInertiaKgM2.value, 5.43646953837e-5, 1e-12);
    near("inrunner outer diameter is stator OD", m.outerDiameterMm.value, 74.0, 1e-12);

    // Changing stator OD alone must not change rotor inertia or rotor mass.
    final pBiggerStator = erobMotorInput({statorOuterDiameterMm: a(78)});
    final mBiggerStator = MotorModel.calculate(pBiggerStator);
    near("stator OD does not alter rotor inertia", mBiggerStator.rotorInertiaKgM2.value, 5.43646953837e-5, 1e-12);
    near("stator OD does not alter rotor mass", mBiggerStator.rotorMassKg.value, 0.192441399588, 1e-11);

    // Outrunner motor: stator OD 50 mm, rotor ID 54 mm, rotor OD 66 mm, bore 16 mm, length 20 mm.
    // rotorMass = 7600 * pi * (0.033^2 - 0.027^2) * 0.02 = 0.171907950004 kg
    // J = 0.5 * 0.171907950004 * (0.033^2 + 0.027^2) = 1.56264326554e-4 kg m^2
    final pOut = erobMotorInput({
      statorOuterDiameterMm: a(50),
      rotorOuterDiameterMm: a(66),
      rotorInnerDiameterMm: a(54),
      innerBoreMm: a(16)
    });
    final mOut = MotorModel.calculate(pOut);
    near("outrunner rotor mass", mOut.rotorMassKg.value, 0.171907950004, 1e-11);
    near("outrunner rotor inertia", mOut.rotorInertiaKgM2.value, 1.56264326554e-4, 1e-12);
    near("outrunner outer diameter is rotor OD", mOut.outerDiameterMm.value, 66.0, 1e-12);

    // --- 3. eRob80H100I V6 genuine prediction (no calibrated 2.3 ohm case) ---
    // Output rated = 0.368866855572 * 100 * 0.85 = 31.3536827236 N m (within +-1 N m of 31 N m)
    // Output peak  = 0.825 * 100 * 0.85 = 70.125 N m (within +-1 N m of 70 N m)
    // Voltage-limited base speed at rated torque (hot R, L=0.1 mH, p=7, I_d=0): 64.0834929139 rpm
    // Operating rating at rated torque: 30.0 rpm (thermal design point < 64.08 rpm electrical ceiling)
    // Stacked length = 20 (motor) + 26 (reducer) + 10 (brake) + 8 (housing/encoders) = 64.0 mm <= 64.2 mm
    // Reflected inertia = (5.43646953837e-5 + 2e-5) * 10000 = 0.743646953837 kg m^2
    // Constant 31 N m, 10 rpm duty: I = 4.42067736185 A, steady dT = 77.6680671081 K < 80 K
    final r = strainWaveReducer();
    final c = erobCandidate(m, r);
    final s = erobSpec();
    final res = Sizing.evaluate(s, c);
    near("eRob80 rated torque", res.ratedTorqueNm.value, 31.3536827236, 1e-8);
    near("eRob80 rated torque within reference tolerance", res.ratedTorqueNm.value, 31.0, 1.0);
    near("eRob80 peak torque", res.peakTorqueNm.value, 70.125, 1e-9);
    near("eRob80 peak torque within reference tolerance", res.peakTorqueNm.value, 70.0, 1.0);
    near("eRob80 rated operating speed", res.speedAtRatedRpm.value, 30.0, 1e-9);
    near("eRob80 electrical voltage ceiling prediction", res.voltageLimitedSpeedAtRatedRpm.value, 64.0834929139, 1e-8);
    yes("thermal operating speed sits below electrical voltage ceiling",
      res.speedAtRatedRpm.value < res.voltageLimitedSpeedAtRatedRpm.value);
    near("eRob80 mass", res.massKg.value, 1.09, 1e-9);
    near("eRob80 stacked axial length", res.stackedLengthMm.value, 64.0, 1e-12);
    near("eRob80 reflected inertia", res.reflectedInertiaKgM2.value, 0.743646953837, 1e-9);
    near("eRob80 constant duty RMS current", res.dutyRmsCurrentA.value, 4.42067736185, 1e-9);
    near("eRob80 constant duty thermal rise", res.dutyPeakRiseK.value, 77.6680671081, 1e-8);
    near("eRob80 motoring duty has zero bus regen", res.dutyPeakRegenPowerW.value, 0.0, 1e-12);
    yes("eRob80 candidate passes all checks", res.failures.length == 0);

    // --- 4. Basis label propagation (never launder Assumed or Stated to Derived) ---
    basisEq("assumed input keeps motor Kt Assumed", m.ktNmPerA.basis, Assumed);
    basisEq("assumed input keeps hot resistance Assumed", m.hotResistanceOhm.basis, Assumed);
    basisEq("assumed input keeps rated torque Assumed", res.ratedTorqueNm.basis, Assumed);
    basisEq("assumed input keeps voltage ceiling Assumed", res.voltageLimitedSpeedAtRatedRpm.basis, Assumed);
    basisEq("assumed input keeps reflected inertia Assumed", res.reflectedInertiaKgM2.basis, Assumed);
    basisEq("assumed input keeps mass Assumed", res.massKg.basis, Assumed);
    basisEq("assumed input keeps stacked length Assumed", res.stackedLengthMm.basis, Assumed);
    basisEq("assumed input keeps duty thermal rise Assumed", res.dutyPeakRiseK.basis, Assumed);
    basisEq("assumed input keeps efficiency Assumed", res.efficiency.basis, Assumed);

    // All Measured inputs -> model outputs are Derived (not Measured), direct efficiency stays Measured.
    final mMeas = MotorModel.calculate(erobMotorInput({basis: Measured}));
    final rMeas = strainWaveReducer(Measured);
    final resMeas = Sizing.evaluate(s, erobCandidate(mMeas, rMeas, Measured));
    basisEq("measured inputs yield Derived motor Kt", mMeas.ktNmPerA.basis, Derived);
    basisEq("measured inputs yield Derived rated torque", resMeas.ratedTorqueNm.basis, Derived);
    basisEq("measured inputs yield Derived mass", resMeas.massKg.basis, Derived);
    basisEq("direct measured efficiency stays Measured", resMeas.efficiency.basis, Measured);

    // Mixed provenance: Measured flux + Measured current limit + Assumed thermal resistance + Stated additional mass.
    final pMix = erobMotorInput({basis: Measured, windingToHousingKPerW: a(5.8)});
    final mMix = MotorModel.calculate(pMix);
    basisEq("measured flux yields Derived Kt despite assumed Rth", mMix.ktNmPerA.basis, Derived);
    basisEq("measured flux and current limit yield Derived peak torque", mMix.peakTorqueNm.basis, Derived);
    basisEq("assumed Rth makes rated current Assumed", mMix.ratedCurrentRmsA.basis, Assumed);
    basisEq("assumed Rth makes rated torque Assumed", mMix.ratedTorqueNm.basis, Assumed);
    final cMix = erobCandidate(mMix, rMeas, Measured, additionalMassKg: st(0.29));
    final resMix = Sizing.evaluate(s, cMix);
    basisEq("stated additional mass propagates Stated to total mass", resMix.massKg.basis, Stated);
    basisEq("assumed motor rated torque propagates Assumed to output rated torque", resMix.ratedTorqueNm.basis,
      Assumed);
    basisEq("measured motor and reducer peak yield Derived output peak torque", resMix.peakTorqueNm.basis, Derived);

    // --- 5. Inductive voltage drop (omega_e * L * I) and regen voltage sign ---
    // High-inductance case: Vbus = 48 V, Kt = 0.12, R_hot = 0.25 (alpha=0), L = 2 mH, p = 10, T = 0.6 N m -> I = 5 A
    // Without inductance: (48/sqrt(6) - 1.25) / 0.04 * 60/(2*pi) = 4379.76528910 rpm
    // With exact I_d = 0 quadrature inductive drop: 1693.22204093 rpm
    final pInd = erobMotorInput({
      polePairs: 10,
      turns: 10,
      fluxPerTurnWb: a(0.012),
      wireLengthPerTurnM: a(1.0),
      wireAreaMm2: a(1.0),
      copperResistivity20COhmM: a(2.5e-8),
      copperTempCoeffPerK: a(0.0),
      inductancePerTurnSquaredH: a(2e-5)
    });
    final mInd = MotorModel.calculate(pInd);
    near("high-inductance L", mInd.inductanceH.value, 0.002, 1e-12);
    near("high-inductance speed includes omega*L*I", MotorModel.speedRpm(mInd, 0.6), 1693.22204093, 1e-7);
    near("phase voltage at speed ceiling equals Vbus/sqrt(6)",
      MotorModel.phaseVoltageRms(mInd, 0.6, 1693.22204093), 19.5959179423, 1e-7);
    yes("regen phase voltage is lower than motoring at same speed",
      MotorModel.phaseVoltageRms(mInd, -0.6, 1693.22204093) < MotorModel.phaseVoltageRms(mInd, 0.6, 1693.22204093));

    // --- 6. Regeneration sign, positive copper heating, bus regen power, and periodic thermal ODE ---
    // Pure continuous regen (-31 N m at +10 rpm):
    // Motor torque = -31 * 0.85 / 100 = -0.2635 N m -> I = 3.19393939394 A (smaller than motoring 4.420677 A)
    // Steady dT = 35.4681198933 K (positive copper heating!), net bus regen = 21.4784623890 W
    final sRegenOnly = erobSpec({dutyProfile: [DutySample(-31, 10, 60)]});
    final resRegenOnly = Sizing.evaluate(sRegenOnly, c);
    near("continuous regen current multiplies by eta", resRegenOnly.dutyRmsCurrentA.value, 3.19393939394, 1e-9);
    near("continuous regen produces positive copper heating", resRegenOnly.dutyPeakRiseK.value, 35.4681198933, 1e-8);
    near("continuous regen returns net power to DC bus", resRegenOnly.dutyPeakRegenPowerW.value, 21.4784623890, 1e-8);
    yes("continuous regen passes", resRegenOnly.failures.length == 0);

    // Three-segment periodic cycle: 20 s motoring (+31, +10), 20 s regen (-31, +10), 20 s idle (0, 0).
    // Verified independently by RK4 ODE integration (diff 3e-13 K):
    // dutyRmsCurrentA = 3.14873716431 A, dutyPeakRiseK = 38.4853820067 K, peakRegenW = 21.4318004815 W
    final sCycle = erobSpec({
      dutyProfile: [
        DutySample(31, 10, 20),
        DutySample(-31, 10, 20),
        DutySample(0, 0, 20)
      ]
    });
    final resCycle = Sizing.evaluate(sCycle, c);
    near("mixed periodic cycle RMS current", resCycle.dutyRmsCurrentA.value, 3.14873716431, 1e-9);
    near("mixed periodic cycle peak thermal rise", resCycle.dutyPeakRiseK.value, 38.4853820067, 1e-8);
    near("mixed periodic cycle peak bus regen power", resCycle.dutyPeakRegenPowerW.value, 21.4318004815, 1e-8);
    yes("mixed periodic cycle passes", resCycle.failures.length == 0);

    // --- 7. Axial length stacking and Nested layout checks ---
    // Stacked: 40 mm reducer + 20 mm motor + 10 mm brake + 8 mm housing = 78 mm > 64.2 mm -> fails "axial stack".
    final rLong = strainWaveReducer(envelope: {outerDiameterMm: a(80), lengthMm: a(40), boreMm: a(18)});
    final resLong = Sizing.evaluate(s, erobCandidate(m, rLong));
    near("oversized axial stack computed", resLong.stackedLengthMm.value, 78.0, 1e-12);
    yes("oversized axial stack rejected", resLong.failures.contains("axial stack"));

    // Missing brake length when spec requires a brake -> fails "brake".
    final cNoBrake = erobCandidate(m, r, brakeLengthMm: a(0));
    yes("missing brake allocation rejected", Sizing.evaluate(s, cNoBrake).failures.contains("brake"));

    // Nested layout: compact reducer (OD 40, length 24, bore 18) nested inside large-bore motor (innerBore 44, length 26).
    final pNest = erobMotorInput({
      statorOuterDiameterMm: a(78),
      rotorOuterDiameterMm: a(60),
      rotorInnerDiameterMm: a(46),
      innerBoreMm: a(44),
      lengthMm: a(26),
      massKg: a(0.5)
    });
    final mNest = MotorModel.calculate(pNest);
    final rNest = strainWaveReducer(envelope: {outerDiameterMm: a(40), lengthMm: a(24), boreMm: a(18)});
    final cNest:ActuatorCandidate = {
      motor: mNest, reducer: rNest,
      outerDiameterMm: a(80), lengthMm: a(48), boreMm: a(18),
      axialLayout: Nested, brakeLengthMm: a(10), additionalLengthMm: a(8),
      additionalMassKg: a(0.2), motorRatedOperatingSpeedRpm: a(3000)
    };
    final resNest = Sizing.evaluate(s, cNest);
    near("nested axial stack is max(motor, reducer) + brake + add", resNest.stackedLengthMm.value, 44.0, 1e-12);
    yes("valid nested layout passes", resNest.failures.length == 0);

    // Nested layout where reducer OD (60 mm) cannot fit inside motor bore (44 mm) -> fails "envelope".
    final rNestBad = strainWaveReducer(envelope: {outerDiameterMm: a(60), lengthMm: a(24), boreMm: a(18)});
    final cNestBad:ActuatorCandidate = {
      motor: mNest, reducer: rNestBad,
      outerDiameterMm: a(80), lengthMm: a(48), boreMm: a(18),
      axialLayout: Nested, brakeLengthMm: a(10), additionalLengthMm: a(8),
      additionalMassKg: a(0.2), motorRatedOperatingSpeedRpm: a(3000)
    };
    yes("impossible radial nesting rejected", Sizing.evaluate(s, cNestBad).failures.contains("envelope"));

    // --- 8. Planetary QDD comparison (10:1 QDD vs 100:1 strain wave & PlanetaryReducer parity) ---
    // QDD motor on 48 V, 15 A RMS (21.2132 A peak, matching drive spec), Kt = 0.50 N m/A, 10:1 planetary (eta = 0.95).
    // R20 = 0.091946666667 ohm, Rhot = 0.122661450667 ohm, Ith = 9.32524634736 A
    // Output rated = 44.2949201499 N m, output peak = 71.25 N m, voltage ceiling = 104.522063950 rpm
    // Reflected inertia = (1.24988540183e-4 + 2e-5) * 100 = 0.014498854018 kg m^2 (>50x lower than 100:1 strain wave)
    final pQdd:MotorInput = {
      busVoltageV: a(48), maxPhaseCurrentRmsA: a(15),
      statorOuterDiameterMm: a(74), rotorOuterDiameterMm: a(52),
      rotorInnerDiameterMm: a(24), innerBoreMm: a(20), lengthMm: a(24),
      polePairs: 14, turns: 20, fluxPerTurnWb: a(0.025),
      wireLengthPerTurnM: a(0.4), wireAreaMm2: a(1.5),
      copperResistivity20COhmM: a(MotorModel.COPPER_RESISTIVITY_20C_OHM_M),
      copperTempCoeffPerK: a(MotorModel.COPPER_TEMP_COEFF_PER_K),
      ambientTempC: a(25), inductancePerTurnSquaredH: a(0.5e-6),
      rotorDensityKgM3: a(7600), windingToHousingKPerW: a(2.5),
      thermalTimeConstantS: a(60), maxWindingRiseK: a(80), massKg: a(0.6)
    };
    final mQdd = MotorModel.calculate(pQdd);
    near("QDD 15 A RMS equals 21.2132 A peak amplitude", mQdd.peakPhaseCurrentAmplitudeA.value, 21.2132034356, 1e-8);
    final rPlan10 = planetaryReducer(10, 30);
    final cPlan10:ActuatorCandidate = {
      motor: mQdd, reducer: rPlan10,
      outerDiameterMm: a(80), lengthMm: a(64), boreMm: a(19),
      axialLayout: Stacked, brakeLengthMm: a(0), additionalLengthMm: a(10),
      additionalMassKg: a(0.25), motorRatedOperatingSpeedRpm: a(2000)
    };
    final sQdd = erobSpec({
      ratedTorqueNm: 35,
      peakTorqueNm: 70,
      shockTorqueNm: 150,
      speedAtRatedRpm: 50,
      maxSpeedRpm: 80,
      dutyProfile: [DutySample(35, 40, 60)],
      massTargetKg: 1.3,
      maxPhaseCurrentRmsA: 15,
      brake: false
    });
    final resPlan10 = Sizing.evaluate(sQdd, cPlan10);
    near("QDD 10:1 rated torque", resPlan10.ratedTorqueNm.value, 44.2949201499, 1e-8);
    near("QDD 10:1 peak torque", resPlan10.peakTorqueNm.value, 71.25, 1e-9);
    near("QDD 10:1 voltage speed ceiling", resPlan10.voltageLimitedSpeedAtRatedRpm.value, 104.522063950, 1e-7);
    near("QDD 10:1 reflected inertia", resPlan10.reflectedInertiaKgM2.value, 0.014498854018, 1e-10);
    yes("10:1 planetary QDD reflected inertia is >50x lower than 100:1 strain wave",
      res.reflectedInertiaKgM2.value / resPlan10.reflectedInertiaKgM2.value > 50.0);
    yes("QDD 10:1 candidate passes", resPlan10.failures.length == 0);

    // Matched-ratio parity with PlanetaryReducer (5:1 default, 0.95 eff: 2 N m -> 9.5 N m, 3000 rpm -> 600 rpm).
    final rPlan5 = planetaryReducer(5, 100);
    final pMatch = erobMotorInput({maxPhaseCurrentRmsA: a(20), turns: 10, fluxPerTurnWb: a(0.01)}); // Kt = 0.1 -> peak motor torque at 20 A = 2.0 N m, voltage ceiling > 3000 rpm
    final mMatch = MotorModel.calculate(pMatch);
    final cPlan5:ActuatorCandidate = {
      motor: mMatch, reducer: rPlan5,
      outerDiameterMm: a(80), lengthMm: a(130), boreMm: a(19),
      axialLayout: Stacked, brakeLengthMm: a(0), additionalLengthMm: a(10),
      additionalMassKg: a(0.25), motorRatedOperatingSpeedRpm: a(3000)
    };
    final sPlan5 = erobSpec({
      ratedTorqueNm: 1,
      peakTorqueNm: 9.5,
      shockTorqueNm: 10,
      speedAtRatedRpm: 100,
      maxSpeedRpm: 200,
      dutyProfile: [DutySample(1, 100, 60)],
      maxLengthMm: 140,
      massTargetKg: 1.5,
      maxPhaseCurrentRmsA: 20,
      brake: false
    });
    final resPlan5 = Sizing.evaluate(sPlan5, cPlan5);
    near("matched 5:1 PlanetaryReducer peak torque parity", resPlan5.peakTorqueNm.value, 9.5, 1e-12);
    near("matched 5:1 PlanetaryReducer speed parity", resPlan5.speedAtRatedRpm.value, 600.0, 1e-12);

    // --- 9. PlaceholderReducer proposal checks ---
    final gen = PlaceholderReducer(r);
    final badSpace = gen.propose({
      outerDiameterMm: 79,
      lengthMm: 64.2,
      boreMm: 18,
      inputSpeedMaxRpm: 3000,
      targetRatioMin: 90,
      targetRatioMax: 110
    },
      {ratedTorqueNm: 31, peakTorqueNm: 70, shockTorqueNm: 100}, null);
    yes("reducer space refusal", badSpace.candidates.length == 0 && badSpace.reasons.contains("reducer envelope"));

    final tooFast = gen.propose({
      outerDiameterMm: 80,
      lengthMm: 64.2,
      boreMm: 18,
      inputSpeedMaxRpm: 10001,
      targetRatioMin: 90,
      targetRatioMax: 110
    },
      {ratedTorqueNm: 31, peakTorqueNm: 70, shockTorqueNm: 100}, null);
    yes("reducer speed refusal", tooFast.reasons.contains("reducer input speed"));

    final rUnknownSpeed = strainWaveReducer(clearMaxInputSpeed: true);
    final unknownSpeedProp = PlaceholderReducer(rUnknownSpeed).propose({
      outerDiameterMm: 80,
      lengthMm: 64.2,
      boreMm: 18,
      inputSpeedMaxRpm: 3000,
      targetRatioMin: 90,
      targetRatioMax: 110
    },
      {ratedTorqueNm: 31, peakTorqueNm: 70, shockTorqueNm: 100}, null);
    yes("unknown reducer input speed rejected",
      unknownSpeedProp.reasons.contains("reducer input speed rating unknown"));

    final validProp = gen.propose({
      outerDiameterMm: 80,
      lengthMm: 64.2,
      boreMm: 18,
      inputSpeedMaxRpm: 3000,
      targetRatioMin: 90,
      targetRatioMax: 110
    },
      {ratedTorqueNm: 31, peakTorqueNm: 70, shockTorqueNm: 100}, null);
    yes("valid reducer proposal", validProp.candidates.length == 1 && validProp.reasons.length == 0);

    // --- 10. Negative checks, PWM frequency, electrical RMS limits & failure deduplication ---
    final cBadBore = erobCandidate(m, r, boreMm: a(81));
    yes("invalid bore rejected", Sizing.evaluate(s, cBadBore).failures.contains("envelope"));

    final pLowV = erobMotorInput({busVoltageV: a(5)});
    final mLowV = MotorModel.calculate(pLowV);
    final resLowV = Sizing.evaluate(s, erobCandidate(mLowV, r));
    yes("low voltage rejected", resLowV.failures.contains("speed voltage"));
    near("low voltage bounds operating speed", resLowV.speedAtRatedRpm.value,
      resLowV.voltageLimitedSpeedAtRatedRpm.value, 1e-9);

    final sLowPwm = erobSpec({pwmKhz: 3.0}); // max f_e = 300 Hz, but 7 * 3000 / 60 = 350 Hz -> fails
    yes("insufficient PWM frequency rejected", Sizing.evaluate(sLowPwm, c).failures.contains("pwm frequency"));

    final sLowCurrentLimit = erobSpec({maxPhaseCurrentRmsA: 8.0}); // motor allows 10 A RMS -> fails electrical limits
    yes("phase RMS current limit enforced",
      Sizing.evaluate(sLowCurrentLimit, c).failures.contains("electrical limits"));

    // Failure deduplication: 3 violating duty samples must report each failure exactly once.
    final sMultiFail = erobSpec({
      dutyProfile: [
        DutySample(170, 120, 10),
        DutySample(170, 120, 10),
        DutySample(170, 120, 10)
      ],
      pwmKhz: 3.0
    });
    final resMultiFail = Sizing.evaluate(sMultiFail, c);
    yes("duty current failure deduplicated", countOf(resMultiFail.failures, "duty current") == 1);
    yes("duty reducer peak torque failure deduplicated",
      countOf(resMultiFail.failures, "duty reducer peak torque") == 1);
    yes("duty reducer input speed failure deduplicated",
      countOf(resMultiFail.failures, "duty reducer input speed") == 1);
    yes("duty speed voltage failure deduplicated", countOf(resMultiFail.failures, "duty speed voltage") == 1);
    yes("pwm frequency failure deduplicated", countOf(resMultiFail.failures, "pwm frequency") == 1);
    yes("thermal overrun detected", countOf(resMultiFail.failures, "duty thermal overrun") == 1);

    println('eRob80 rated=${res.ratedTorqueNm.value} peak=${res.peakTorqueNm.value} opSpeed=${res.speedAtRatedRpm.value} vCeil=${res.voltageLimitedSpeedAtRatedRpm.value} mass=${res.massKg.value} stack=${res.stackedLengthMm.value}');
    println('ActuatorTests: $checks assertions passed');
  }
}
