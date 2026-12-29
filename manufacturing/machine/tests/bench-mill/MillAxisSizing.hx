import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.milling.MillBeltSpindle;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillSpindleDrivePart;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingPulley;
/** Axis load and transmission parameters referred to the motor shaft. */
typedef AxisMechanics = {
  mass:Float,
  q:Float,
  efficiency:Float,
  rotary:Float,
  gravity:Float,
  drag:Float
}
/** The move a sizing screen assumes: a cutting traverse at `feed` against `cuttingN`, a rapid return, a powered dwell. */
typedef AxisDuty = {
  var rapidMmMin:Float;
  var feedMmMin:Float;
  var acceleration:Float;
  var cuttingN:Float;
  var guideDragN:Float;
}
private typedef DutyPhase = {
  var name:String;
  var seconds:Float;
  var speedMmPerSecond:Float;
  var acceleration:Float;
  var cuttingN:Float;
}
typedef Demand = {
  var peakNm:Float;
  var rmsNm:Float;
  var maximumRpm:Float;
  var loadInertiaKgM2:Float;
  var inertiaRatio:Float;
  var cycleSeconds:Float;
  var phases:Array<PhaseDemand>;
}
typedef PhaseDemand = {
  var name:String;
  var seconds:Float;
  var motorRpm:Float;
  var torqueUpperBoundNm:Float;
}
private typedef AxisData = {
  var axis:String;
  var root:String;
  var motor:String;
  var screw:String;
  var rotating:Array<String>;
  var bearingSpan:Float;
  var stroke:Float;
  var travel:Float;
  var vertical:Bool;
}
/** One catalogue servo screened against an axis's duty. */
typedef ServoCandidate = {
  var motor:String;
  var watts:Int;
  var voltage:Float;
  var brake:Bool;
  var rmsNm:Float;
  var peakNm:Float;
  var inertiaRatio:Float;
  var torqueAndSpeedScreenPass:Bool;
  var sustainedCutScreenPass:Bool;
  var studyInertiaTargetPass:Bool;
  var mountingCompatibleConfirmed:Bool;
  var brakeHoldingCapacityConfirmed:Bool;
}
/** Holding torque a vertical axis needs with the servo unpowered. */
typedef HoldingReport = {
  var frictionlessHoldingNm:Float;
  var requiredHoldingWithReserveNm:Float;
  var internalBrakePresent:Bool;
  var holdingCapacityQualified:Bool;
  var qualification:String;
}
typedef AxisSizingReport = {
  var axis:String;
  var status:String;
  var motor:String;
  var ratingsBasis:String;
  var cadMovingMassKg:Float;
  var payloadKg:Float;
  var totalTranslatingMassKg:Float;
  var movingMembers:Array<{member:String, kg:Float}>;
  var rotatingInertiaMembers:Array<{member:String, ownAxisKgM2:Float, referredToMotorKgM2:Float}>;
  var rotaryLoadInertiaAtMotorKgM2:Float;
  var leadMm:Float;
  var screwRevolutionsPerMotorRevolution:Float;
  var efficiency:Float;
  var runningRotaryDragNm:Float;
  var dutyStrokeMm:Float;
  var travelMm:Float;
  var demand:Demand;
  var ratedTorqueNm:Float;
  var peakTorqueNm:Float;
  var rmsUtilizationWithReserve:Float;
  var peakUtilizationWithReserve:Float;
  var motorRatedRpm:Float;
  var motorMaxRpm:Float;
  var requiredScrewRpm:Float;
  var screwSpeedLimitRpm:Float;
  var bearingSpanMm:Float;
  var sustainedCutTorqueNm:Float;
  var sustainedCutUtilizationWithReserve:Float;
  var sustainedCutScreenPass:Bool;
  var ratedSpeedRegion:Bool;
  var torqueAndSpeedScreenPass:Bool;
  var studyInertiaTargetPass:Bool;
  /** Null for a horizontal axis. */
  var zHolding:Null<HoldingReport>;
  var leadshineCandidates:Array<ServoCandidate>;
}
/** A larger spindle motor on the head: the Z axis that carries it and the spindle's own power screen. */
private typedef SpindleVariant = {
  var spindleMotor:String;
  var zAxis:AxisSizingReport;
  var spindle:{
    targetRpm:Int,
    targetOutputWatts:Int,
    motorRpmAtTarget:Float,
    motorRatedRpm:Float,
    outputWattsAtRatedPoint:Float,
    ratedPowerScreenPass:Bool,
    continuousAtTargetQualified:Bool,
    missing:String
  };
}

/** Local-model screening. Conservative torque magnitudes deliberately do not
 * cancel gravity, cutting or inertia; the reported RMS is an upper bound.
 */
class MillAxisSizing {
  public static final PAYLOAD_KG = 20.0;
  public static final CUTTING_N = 500.0;
  public static final ACCELERATION = 1.0;
  public static final RAPID_MM_MIN = 10000.0;
  public static final FEED_MM_MIN = 3000.0;
  public static final GUIDE_DRAG_N = 30.0;
  public static final RESERVE = 1.25;
  public static final INERTIA_RATIO_TARGET = 10.0;
  static final G = 9.80665;
  /** The study inputs every existing screen uses. */
  public static final STUDY:AxisDuty = {
    rapidMmMin: RAPID_MM_MIN,
    feedMmMin: FEED_MM_MIN,
    acceleration: ACCELERATION,
    cuttingN: CUTTING_N,
    guideDragN: GUIDE_DRAG_N
  };

  static function member(a:MachineAssembly, id:String):MachineComponent {
    for (m in a.components()) {
      if (m.id == id) return m.component;
    }
    throw 'Missing sizing member $id';
  }
  static function descends(id:String, root:String, parents:Map<String, String>):Bool {
    final seen:Map<String, Bool> = [];
    var cur:Null<String> = id;
    while (cur != null && !seen.exists(cur)) {
      if (cur == root) return true;
      seen.set(cur, true);
      cur = parents.get(cur);
    }
    return false;
  }
  /** Mass of every member that moves with `root` through the mate tree. */
  public static function movingMass(a:MachineAssembly, root:String):Float {
    final parents = a.mateParents();
    var mass = 0.0;
    for (m in a.components()) {
      if (descends(m.id, root, parents)) mass += m.component.massProperties().mass;
    }
    return mass;
  }
  static function cycle(stroke:Float, ?duty:AxisDuty):Array<DutyPhase> {
    if (duty == null) duty = STUDY;
    final phases:Array<DutyPhase> = [];
    final a = duty.acceleration;
    for (leg in [
      {name: "cut", speed: duty.feedMmMin / 60, force: duty.cuttingN},
      {name: "rapid return", speed: duty.rapidMmMin / 60, force: 0.0}
    ]) {
      final v = Math.min(leg.speed, Math.sqrt(stroke * a * 1000));
      final ramp = v / (a * 1000);
      final cruise = Math.max(0, stroke / v - ramp);
      phases.push({
        name: leg.name + " accelerate",
        seconds: ramp,
        speedMmPerSecond: v,
        acceleration: a,
        cuttingN: leg.force
      });
      if (cruise > 0) {
        phases.push({
          name: leg.name + " cruise",
          seconds: cruise,
          speedMmPerSecond: v,
          acceleration: 0,
          cuttingN: leg.force
        });
      }
      phases.push({
        name: leg.name + " decelerate",
        seconds: ramp,
        speedMmPerSecond: v,
        acceleration: a,
        cuttingN: leg.force
      });
    }
    phases.push({name: "powered dwell", seconds: 1, speedMmPerSecond: 0, acceleration: 0, cuttingN: 0});
    return phases;
  }
  /** q is metres of travel per motor radian; rotary inertia is already referred
   * to the motor. Efficiency penalizes load inertia, not the motor's own rotor.
   */
  public static function demand(mechanics:AxisMechanics,
      rotor:Float,
      stroke:Float,
      ?duty:AxisDuty):Demand {
    final mass = mechanics.mass;
    final q = mechanics.q;
    final efficiency = mechanics.efficiency;
    final rotary = mechanics.rotary;
    final gravity = mechanics.gravity;
    final drag = mechanics.drag;
    if (duty == null) duty = STUDY;
    if (!(mass > 0) || !(q > 0) || !(efficiency > 0
      && efficiency <= 1) || !(rotor > 0) || rotary < 0 || !Math.isFinite(mass + q + rotary + rotor + gravity + drag)
      || gravity < 0 || drag < 0 || !(stroke > 0)) {
      throw "Invalid axis sizing input";
    }
    var peak = 0.0;
    var squares = 0.0;
    var time = 0.0;
    var rpm = 0.0;
    final phases:Array<PhaseDemand> = [];
    for (p in cycle(stroke, duty)) {
      final speed = p.speedMmPerSecond / 1000 / q;
      final alpha = p.acceleration / q;
      final force = gravity + (p.speedMmPerSecond > 0 ? duty.guideDragN + p.cuttingN : 0) + mass * p.acceleration;
      final torque = force * q / efficiency + (rotary / efficiency + rotor) * alpha + (p.speedMmPerSecond > 0
        ? drag : 0);
      peak = Math.max(peak, torque);
      squares += torque * torque * p.seconds;
      time += p.seconds;
      rpm = Math.max(rpm, speed * 60 / (2 * Math.PI));
      phases.push({name: p.name, seconds: p.seconds, motorRpm: speed * 60 / (2 * Math.PI), torqueUpperBoundNm: torque});
    }
    final load = mass * q * q + rotary;
    return {
      peakNm: peak,
      rmsNm: Math.sqrt(squares / time),
      maximumRpm: rpm,
      loadInertiaKgM2: load,
      inertiaRatio: load / rotor,
      cycleSeconds: time,
      phases: phases
    };
  }
  static function near(a:Float, b:Float, label:String):Void {
    if (!Math.isFinite(a) || Math.abs(a - b) > 1e-6) throw '$label: $a != $b';
  }
  static function checks():Void {
    // Analytical inertial reflection: 100 kg on a 5 mm lead, direct drive.
    final q = 0.005 / (2 * Math.PI);
    final d = demand({mass: 100, q: q, efficiency: 1, rotary: 0, gravity: 0, drag: 0}, 0.0001, 50);
    near(d.loadInertiaKgM2, 100 * q * q, "linear inertia reflection");
    final expected = (100 + GUIDE_DRAG_N + CUTTING_N) * q + 0.0001 / q;
    near(d.peakNm, expected, "force and rotor acceleration torque");
    final heavier = demand({mass: 200, q: q, efficiency: 1, rotary: 0, gravity: 0, drag: 0}, 0.0001, 50);
    if (heavier.peakNm <= d.peakNm) throw "Payload must increase acceleration demand";
    final vertical = demand({mass: 100, q: q, efficiency: 0.9, rotary: 0, gravity: 100 * G, drag: 0}, 0.0001, 50);
    near(vertical.phases[vertical.phases.length - 1].torqueUpperBoundNm, 100 * G * q / 0.9, "powered gravity dwell");
    final shortCycle = cycle(1);
    var distance = 0.0;
    for (p in shortCycle) {
      if (p.name.contains("rapid return")) {
        distance += p.speedMmPerSecond * p.seconds
          * (p.acceleration > 0 ? 0.5 : 1);
      }
    }
    near(distance, 1, "short triangular return covers commanded distance");
    if (d.rmsNm > d.peakNm) throw "RMS cannot exceed peak";
    println("Axis sizing analytical checks passed");
  }
  static function axisReport(a:MachineAssembly, data:AxisData):AxisSizingReport {
    final parents = a.mateParents();
    var mass = 0.0;
    final masses:Array<{member:String, kg:Float}> = [];
    for (m in a.components()) {
      if (descends(m.id, data.root, parents)) {
        final p = m.component.massProperties();
        mass += p.mass;
        masses.push({member: m.id, kg: p.mass});
      }
    }
    if (masses.length == 0) throw 'No moving members for ${data.axis}';
    final motor = cast(member(a, data.motor), ServoMotor);
    final screw = cast(member(a, data.screw), LeadScrew);
    final nut = cast(member(a, data.axis == "z" ? "zAxis/nut" : "xyStage/nut" + data.axis.toUpperCase()), LeadScrewNut);
    final relation = LeadScrew.relation(screw, nut, 1);
    var ratio = 1.0;
    var beltEfficiency = 1.0;
    var beltDrag = 0.0;
    if (data.axis == "x") {
      final belt = cast(member(a, "xyStage/beltX"), TimingBelt);
      final transmission = TimingBelt.reduction(belt,
        cast(member(a, "xyStage/motorPulleyX"), TimingPulley),
        cast(member(a, "xyStage/screwPulleyX"), TimingPulley),
        1);
      ratio = Math.abs(transmission.ratio);
      beltEfficiency = transmission.efficiency;
      beltDrag = transmission.drag ?? 0;
    }
    var rotary = 0.0;
    final inertias:Array<{member:String, ownAxisKgM2:Float, referredToMotorKgM2:Float}> = [];
    for (id in data.rotating) {
      final p = member(a, id).massProperties();
      if (p.inertia == null) throw 'Missing rotating inertia for $id';
      final own = (p.inertia.zz
        + p.mass * (p.centreOfMass.x * p.centreOfMass.x + p.centreOfMass.y * p.centreOfMass.y)) * 1e-6;
      final scale = id == "xyStage/motorPulleyX" ? 1.0 : ratio * ratio;
      rotary += own * scale;
      inertias.push({member: id, ownAxisKgM2: own, referredToMotorKgM2: own * scale});
    }
    final loaded = mass + (data.vertical ? 0 : PAYLOAD_KG);
    final q = ratio / (1000 * Math.abs(relation.ratio));
    final efficiency = relation.efficiency * beltEfficiency;
    final drag = (relation.drag ?? 0) * ratio / beltEfficiency + beltDrag;
    final gravity = data.vertical ? loaded * G : 0;
    final mechanics:AxisMechanics = {
      mass: loaded,
      q: q,
      efficiency: efficiency,
      rotary: rotary,
      gravity: gravity,
      drag: drag
    };
    final d = demand(mechanics, motor.rating.rotorInertia, data.stroke);
    final sustainedCut = (gravity + GUIDE_DRAG_N + CUTTING_N) * q / efficiency + drag;
    final critical = screw.criticalSpeed(Fixed, Simple, data.bearingSpan) * 60 / (2 * Math.PI);
    final screwRpm = d.maximumRpm * ratio;
    final availableRated = motor.rating.ratedTorque / RESERVE;
    final ratedSpeed = motor.rating.ratedSpeed * 60 / (2 * Math.PI);
    final maxSpeed = motor.rating.maxSpeed * 60 / (2 * Math.PI);
    final powerPass = d.rmsNm <= availableRated
      && d.peakNm * RESERVE <= motor.rating.peakTorque && d.maximumRpm <= ratedSpeed && screwRpm <= critical;
    final hold = gravity * q; // frictionless backdrive is conservative; no reliance on guide friction.
    final candidates:Array<ServoCandidate> = [];
    for (name in LeadshineServo.catalog().designations()) {
      final candidate = LeadshineServo.model(name);
      final r = candidate.rating;
      final cd = demand(mechanics, r.rotorInertia, data.stroke);
      final speedOK = cd.maximumRpm <= r.ratedSpeed * 60 / (2 * Math.PI);
      final passes = cd.rmsNm * RESERVE <= r.ratedTorque
        && cd.peakNm * RESERVE <= r.peakTorque && speedOK && screwRpm <= critical;
      candidates.push({
        motor: name,
        watts: candidate.spec.watts,
        voltage: candidate.spec.voltage,
        brake: candidate.spec.brake,
        rmsNm: cd.rmsNm,
        peakNm: cd.peakNm,
        inertiaRatio: cd.inertiaRatio,
        torqueAndSpeedScreenPass: passes,
        sustainedCutScreenPass: sustainedCut * RESERVE <= r.ratedTorque,
        studyInertiaTargetPass: cd.inertiaRatio <= INERTIA_RATIO_TARGET,
        mountingCompatibleConfirmed: false,
        brakeHoldingCapacityConfirmed: false
      });
    }
    return {
      axis: data.axis,
      status: powerPass ? "preliminary torque/speed screen passes; supplier qualification pending"
        : "preliminary screen fails or needs speed-dependent curve",
      motor: motor.designation,
      ratingsBasis: '${motor.ratingsBasis}',
      cadMovingMassKg: mass,
      payloadKg: data.vertical ? 0 : PAYLOAD_KG,
      totalTranslatingMassKg: loaded,
      movingMembers: masses,
      rotatingInertiaMembers: inertias,
      rotaryLoadInertiaAtMotorKgM2: rotary,
      leadMm: Math.abs(screw.thread.signedLead()),
      screwRevolutionsPerMotorRevolution: ratio,
      efficiency: efficiency,
      runningRotaryDragNm: drag,
      dutyStrokeMm: data.stroke,
      travelMm: data.travel,
      demand: d,
      ratedTorqueNm: motor.rating.ratedTorque,
      peakTorqueNm: motor.rating.peakTorque,
      rmsUtilizationWithReserve: d.rmsNm * RESERVE / motor.rating.ratedTorque,
      peakUtilizationWithReserve: d.peakNm * RESERVE / motor.rating.peakTorque,
      motorRatedRpm: ratedSpeed,
      motorMaxRpm: maxSpeed,
      requiredScrewRpm: screwRpm,
      screwSpeedLimitRpm: critical,
      bearingSpanMm: data.bearingSpan,
      sustainedCutTorqueNm: sustainedCut,
      sustainedCutUtilizationWithReserve: sustainedCut * RESERVE / motor.rating.ratedTorque,
      sustainedCutScreenPass: sustainedCut * RESERVE <= motor.rating.ratedTorque,
      ratedSpeedRegion: d.maximumRpm <= ratedSpeed,
      torqueAndSpeedScreenPass: powerPass,
      studyInertiaTargetPass: d.inertiaRatio <= INERTIA_RATIO_TARGET,
      zHolding: data.vertical ? {
        frictionlessHoldingNm: hold, requiredHoldingWithReserveNm: hold * RESERVE,
        internalBrakePresent: (motor is LeadshineServo) && cast(motor,
          LeadshineServo).spec.brake, holdingCapacityQualified: false,
        qualification: "Internal Leadshine brake torque and timing are unpublished locally; dynamic stopping, release sequencing and power-loss safety unqualified"
      }
        : null,
      leadshineCandidates: candidates
    };
  }
  public static function main():Void {
    checks();
    if (std.process.Environment.arguments().contains("--checks-only")) return;
    final c = MillMotorStudy.context();
    final z = c.frame.zAxis;
    final xy = c.frame.xyAxis;
    if (z == null || xy == null) throw "Missing frame axis layouts";
    final axes:Array<AxisData> = [
      {
        axis: "x",
        root: "xyStage/blockX0",
        motor: "xyStage/motorX",
        screw: "xyStage/screwX",
        rotating: ["xyStage/screwX", "xyStage/screwRetainerX", "xyStage/screwPulleyX", "xyStage/motorPulleyX"],
        bearingSpan: xy.xFloatingX - xy.xFixedX,
        stroke: 50,
        travel: 2 * xy.xHalfTravel,
        vertical: false
      },
      {
        axis: "y",
        root: "xyStage/blockY0",
        motor: "xyStage/motorY",
        screw: "xyStage/screwY",
        rotating: ["xyStage/screwY", "xyStage/screwRetainerY", "xyStage/couplingY"],
        bearingSpan: Math.abs(xy.yFixedY - xy.yFloatingY),
        stroke: 50,
        travel: 2 * xy.yHalfTravel,
        vertical: false
      },
      {
        axis: "z",
        root: "zAxis/blockLeftLower",
        motor: "zAxis/motor",
        screw: "zAxis/screw",
        rotating: ["zAxis/screw", "zAxis/coupling"],
        bearingSpan: Math.abs(z.fixedZ - z.floatingZ),
        stroke: 50,
        travel: Math.abs(z.lower),
        vertical: true
      }
    ];
    final baseline = MillFramePreview.concept(c.reference, c.frame);
    final baseReports = [for (axis in axes) axisReport(baseline,
      axis)];
    near(baseReports[2].cadMovingMassKg,
      MillMotorStudy.movingMass(baseline),
      "Z moving subtree agrees with spindle study");
    if (baseReports[1].cadMovingMassKg <= baseReports[0].cadMovingMassKg) throw "Y must include nested X stage mass";
    for (axis in baseReports) {
      near(axis.requiredScrewRpm, 2000, "5 mm lead and 10 m/min direct or equal-pulley drive");
      if (axis.demand.rmsNm > axis.demand.peakNm) throw "Model RMS exceeds peak";
    }
    final variants:Array<SpindleVariant> = [];
    for (p in [
      {name: "ELM2L-1500LA100FT-H MS1AE", motor: 80, spindle: 30},
      {name: "ELM2M-2000LB130F-H", motor: 80, spindle: 25},
      {name: "ELM2M-2900LD180FT-H", motor: 96, spindle: 18}
    ]) {
      final drive = MillMotorStudy.selection(c.frame, p.name, p.motor, p.spindle);
      final a = MillFramePreview.concept(c.reference,
        c.frame,
        MillBeltSpindle(0, drive));
      final m = drive.motor();
      final variantZ = axisReport(a, axes[2]);
      if (variantZ.cadMovingMassKg
        <= baseReports[2].cadMovingMassKg) {
        throw "Larger spindle arrangement should increase Z mass";
      }
      variants.push({
        spindleMotor: p.name,
        zAxis: variantZ,
        spindle: {
          targetRpm: 8000,
          targetOutputWatts: 2200,
          motorRpmAtTarget: 8000 / drive.speedRatio(),
          motorRatedRpm: m.rating.ratedSpeed * 60 / (2 * Math.PI),
          outputWattsAtRatedPoint: m.rating.ratedTorque * m.rating.ratedSpeed * 0.95,
          ratedPowerScreenPass: m.rating.ratedTorque * m.rating.ratedSpeed * 0.95 >= 2200,
          continuousAtTargetQualified: false,
          missing: "matched continuous curve/duty, belt power and spindle bearing limits"
        }
      });
    }
    final compactLayout = MillCapacityLayout();
    final compact = MillCapacityStudy.build(compactLayout, false);
    final compactZ = compactLayout.zLayout();
    final compactZReport = axisReport(compact,
      {
        axis: "z",
        root: "zAxis/blockLeftLower",
        motor: "zAxis/motor",
        screw: "zAxis/screw",
        rotating: ["zAxis/screw", "zAxis/coupling"],
        bearingSpan: Math.abs(compactZ.fixedZ - compactZ.floatingZ),
        stroke: 50,
        travel: Math.abs(compactZ.lower),
        vertical: true
      });
    final installedDrive = MillSpindleDrivePart.installed(z.headHeight);
    final installedMotor = installedDrive.motor();
    final installedWatts = installedMotor.rating.ratedTorque * installedMotor.rating.ratedSpeed * 0.95;
    final report = {
      status: "local mechanical model preliminary sizing; no axis has a supplier-qualified motor/drive selection",
      scope: "Small XYZ and Compact Z; Compact XY drives remain unfitted; legacy BenchMill control model is different",
      assumptions: {
        payloadKg: PAYLOAD_KG,
        cuttingForcePerAxisN: CUTTING_N,
        accelerationMPerS2: ACCELERATION,
        rapidMmMin: RAPID_MM_MIN,
        cuttingFeedMmMin: FEED_MM_MIN,
        extraGuideAndSealDragN: GUIDE_DRAG_N,
        reserveFactor: RESERVE,
        inertiaRatioStudyTarget: INERTIA_RATIO_TARGET,
        duty: "50 mm cutting traverse, 50 mm rapid return, 1 second powered dwell; triangular profiles when needed",
        provenance: "20 kg/500 N/1 m/s² match MillDesignStudy; feeds, drag, reserve, duty and inertia target are explicit study assumptions",
        torqueModel: "upper bound sums gravity, cutting, drag and inertia magnitudes without cancellation; RMS of those bounds; assumes nameplate torque through rated speed only",
        inertia: "CAD rotating inertia excludes motor shaft because motor rotor inertia already includes it; screw side reflected by ratio squared; belt mass excluded",
        criticalSpeed: "existing LeadScrew Euler-Bernoulli model, BK fixed/BF simple, bearing centre span, 80% first bending speed",
        candidateScope: "isolated motor comparison with unchanged mechanics; no supplier interchangeability, voltage/drive compatibility or candidate mass propagation to other axes claimed"
      },
      axes: baseReports,
      compactZAxis: compactZReport,
      baselineSpindle: {
        motor: installedMotor.designation,
        targetRpm: 8000,
        targetOutputWatts: 2200,
        spindleToMotorSpeedRatio: installedDrive.speedRatio(),
        motorRpmAtTarget: 8000 / installedDrive.speedRatio(),
        assumedBeltEfficiency: 0.95,
        outputWattsAtRatedPoint: installedWatts,
        ratedPowerScreenPass: installedWatts >= 2200,
        continuousAtTargetQualified: false,
        note: "Selected 1.5 kW motor does not meet the historical 2.2 kW tool-output target"
      },
      spindleAlternatives: variants,
      blockers: [
        "Selected Leadshine motors are not yet qualified with installed drives and wiring",
        "Matched motor/drive torque-speed and thermal duty curves",
        "Measured friction, process cutting loads and production cycle",
        "Regenerative energy and bus/braking resistor limits",
        "Z brake supplier holding and emergency-stop data, power-loss validation",
        "Screw DN, buckling, axial load, bearings and coupling/belt capacity",
        "Servo tuning, stiffness, backlash and following error are not established by torque sizing"
      ]
    };
    var dir = std.process.Environment.variable("MILL_AXIS_SIZING_OUTPUT");
    if (dir == null) dir = std.fs.Files.workingDirectory().toString() + "/build/axis-sizing";
    if (!std.fs.Files.metadata(dir).isOk()) std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/axis-sizing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println("Axis sizing model checks passed: XYZ loads, nesting, spindle mass alternatives and drive speed");
    println("Axis sizing report: " + dir + "/axis-sizing.json");
  }
}
