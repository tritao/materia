import materia.machine.motion.LinearDriveSizing;
import materia.machine.motion.LinearDriveSizing.LinearDriveDemand;
import materia.machine.motion.LinearDriveSizing.LinearDriveInput;
import materia.machine.motion.RackDriveSizing;
import materia.machine.motion.RackDriveSizing.RackCompliance;
import materia.machine.motion.RackDriveSizing.RackToothStrength;
import materia.machine.motion.BrakeServo;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.PlanetaryReducer;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.transmission.HelicalPinion;
import materia.machine.motion.transmission.HelicalRack;
import materia.machine.motion.transmission.PreloadedPinionMount;
import materia.machine.motion.transmission.TimingBelt;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import SheetRouterRackRating.RouterRackRating;

/** Another drive for the same axis load, screened beside the selected one. */
typedef RouterDriveAlternative = {
  var selection:String;
  /** Set only where the alternative's mounting has been looked at. */
  @:optional var mountingQualified:Bool;
  var demand:LinearDriveDemand;
}
typedef RouterDriveAccuracy = {
  var axisStiffnessNPerM:Float;
  var cuttingAndReversalM:Float;
  var reservedAccelerationAndReversalM:Float;
  var cuttingDriveBudgetM:Float;
  var accelerationDriveBudgetM:Float;
  var idealDriveOnlyHz:Float;
  var hingeComplianceFraction:Float;
  var halfHingeStiffnessHz:Float;
  var tenPercentHeavierHz:Float;
}
typedef RouterReducerLoads = {
  var peakOutputNm:Float;
  var ratedOutputNm:Float;
  var axialN:Float;
  var radialN:Float;
  var preloadN:Float;
  var requiredPreloadN:Float;
}
typedef RouterBeltAlternative = {
  var series:RackCompliance;
  var axialRigidityN:Float;
  var freeSpanM:Float;
  var inputTeeth:Int;
  var outputTeeth:Float;
  var drivenPitchDiameterMm:Float;
  var toothCapacityQualified:Bool;
  var packagingQualified:Bool;
}
typedef RouterScrewReport = {
  var nominalMm:Float;
  var rootMm:Float;
  var lengthMm:Float;
  var criticalRpm:Float;
  var bucklingN:Float;
  var stiffnessNPerM:Float;
  var backlashM:Float;
  var alternative20CriticalRpm:Float;
  var alternative20BucklingN:Float;
  var requested15MMinRpm:Float;
  var selectedRapidMmPerMinute:Float;
  var brakeHoldingNm:Float;
  var requiredBrakeNm:Float;
}
/** The drive screen of one axis. X and Y have the rack drive's fields and no `screw`; Z has the reverse. */
typedef RouterAxisSizing = {
  var axis:String;
  var movingMassKg:Float;
  var movingMembers:Array<{id:String, kg:Float}>;
  var motor:String;
  var input:LinearDriveInput;
  var motorRatings:{ratedNm:Float, peakNm:Float, ratedRpm:Float, maxRpm:Float, rotorInertiaKgM2:Float};
  var rotatingOutputInertiaKgM2:Float;
  var demand:LinearDriveDemand;
  var alternatives:Array<RouterDriveAlternative>;
  var torqueUtilizationWithReserve:{peak:Float, rms:Float, sustained:Float};
  var driveAccuracy:Null<RouterDriveAccuracy>;
  var catalogueRack:Null<RouterRackRating>;
  var tooth:Null<RackToothStrength>;
  var reducer:Null<RouterReducerLoads>;
  var compliance:Null<RackCompliance>;
  var beltAlternative:Null<RouterBeltAlternative>;
  var screw:Null<RouterScrewReport>;
  var failures:Array<String>;
}

/** Reproducible preliminary sizing from the authored moving member masses, not the SR0 estimates. */
class SheetRouterSizing {
  public static final ACCELERATION = 3.0;
  public static final CUTTING_N = SheetRouterCutting.forceEnvelopeN();
  public static final DRAG_N = 30.0;
  public static final RESERVE = 1.5;
  public static function moving(machine:SheetRouter, axis:String):{kg:Float, members:Array<{id:String, kg:Float}>} {
    var definition = machine.definition(), root:Null<String> = null, parents = machine.mateParents();
    for (joint in definition.joints) {
      if (joint.id == axis && joint.role == AssemblyJointRole.Tree) root = joint.child;
    }
    if (root == null) throw "Sizing axis has no tree joint: " + axis;
    var total = 0.0, members:Array<{id:String, kg:Float}> = [];
    for (member in machine.components()) {
      var cursor:Null<String> = member.id, seen:Map<String, Bool> = [];
      while (cursor != null && !seen.exists(cursor) && cursor != root) {
        seen.set(cursor, true);
        cursor = parents.get(cursor);
      }
      if (cursor != root) continue;
      final mass = member.component.massProperties().mass;
      total += mass;
      members.push({id: member.id, kg: mass});
    }
    // Count an entire routed chain when its moving carrier follows this axis,
    // unless that chain is already in the subtree. This bounds varying suspended mass.
    for (binding in machine.cableChainBindings) {
      var cursor:Null<String> = binding.carrier;
      while (cursor != null && cursor != root) cursor = parents.get(cursor);
      var counted = false;
      for (member in members) {
        if (member.id == binding.member) counted = true;
      }
      if (cursor == root && !counted) {
        final kg = machine.component(binding.member).massProperties().mass;
        total += kg;
        members.push({id: binding.member + " (whole chain upper bound)", kg: kg});
      }
    }
    if (!(total > 0)) throw "Sizing found no moving mass";
    return {kg: total, members: members};
  }
  /** Each driven output member rotates about its local +Z axis through the origin.
   * CAD centroidal tensor plus parallel-axis term, kg mm² -> kg m².
   * Motor shaft is excluded: rotor nameplate inertia already includes it.
   */
  public static function rotary(machine:SheetRouter, ids:Array<String>):Float {
    var result = 0.0;
    for (id in ids) {
      final mass = machine.component(id).massProperties();
      final tensor = mass.inertia;
      if (tensor == null) throw "Missing rotary inertia for " + id;
      result += (tensor.zz
        + mass.mass * (mass.centreOfMass.x * mass.centreOfMass.x + mass.centreOfMass.y * mass.centreOfMass.y)) * 1e-6;
    }
    return result;
  }
  public static function report(machine:SheetRouter, axis:String):RouterAxisSizing {
    final mass = moving(machine, axis);
    final vertical = axis == "z";
    final suffix = axis == "y" ? "YLeft" : axis.toUpperCase();
    final motorPart = machine.component("motor" + suffix);
    var rating:materia.machine.motion.ServoMotor.ServoRating;
    // Read the actual wrapped motor rather than duplicating its catalogue selection.
    if ((motorPart is ServoMotor)) rating = cast(motorPart, ServoMotor).rating;
    else if ((motorPart is BrakeServo)) rating = cast(motorPart, BrakeServo).motor.rating;
    else throw "Sizing requires a selected servo motor: " + motorPart.designation;
    final reducer:Null<PlanetaryReducer> = vertical
      ? null : cast(machine.component("pinion" + suffix + "Reducer"), PlanetaryReducer);
    final pinion:Null<HelicalPinion> = vertical ? null : cast(machine.component("pinion" + suffix), HelicalPinion);
    final rack:Null<HelicalRack> = vertical
      ? null : materia.machine.motion.transmission.RackGeometry.nominalHelical(machine.component("rack" + suffix));
    final preload:Null<PreloadedPinionMount> = vertical
      ? null : cast(machine.component("pinion" + suffix + "Preload"), PreloadedPinionMount);
    final inputInertia = reducer?.n("inputInertia") ?? 0.0;
    final ratio = reducer?.n("ratio") ?? 1.0;
    final radius = pinion == null ? cast(machine.component("screwZ"),
      LeadScrew).thread.lead / 1000 / (2 * Math.PI) : pinion.pitchDiameter() / 2000;
    final rotating = rotary(machine,
      vertical ? ["screwZ", "screwZCoupling"] : ["pinion" + suffix, "pinion" + suffix + "OutputShaft"]);
    final input:LinearDriveInput = {
      massKg: mass.kg,
      motors: axis == "y" ? 2 : 1,
      metresPerRadian: radius / ratio,
      efficiency: rack == null || reducer == null ? 0.9 : rack.n("efficiency") * reducer.n("efficiency"),
      rotaryInertiaKgM2: rotating / (ratio * ratio) + inputInertia,
      acceleration: ACCELERATION,
      velocity: vertical ? machine.routerSpec.rapidZMmPerMinute / 60000 : 40.0 / 60,
      strokeM: 0.1,
      cuttingForceN: CUTTING_N,
      dragForceN: DRAG_N,
      gravityForceN: vertical ? mass.kg * 9.80665 : 0,
      rotaryDragNm: vertical ? cast(machine.component("screwZNut"), LeadScrewNut).drag() : 0,
      reserve: RESERVE
    };
    final demand = LinearDriveSizing.demand(input, rating);
    final failures = demand.failures.copy();
    var catalogueRack:Null<RouterRackRating> = null;
    var toothReport:Null<RackToothStrength> = null;
    var compliance:Null<RackCompliance> = null;
    var reducerLoads:Null<RouterReducerLoads> = null;
    var belt:Null<RouterBeltAlternative> = null;
    var screwReport:Null<RouterScrewReport> = null;
    var accuracy:Null<RouterDriveAccuracy> = null;
    if (!vertical) {
      if (reducer == null || pinion == null || rack == null || preload == null)
        throw 'Horizontal axis $axis requires reducer, pinion, rack and preload components';
      final tooth = RackDriveSizing.strength(pinion, demand.peakForcePerMotorN * RESERVE, 1.5, preload.preload());
      toothReport = tooth;
      final rackRating = SheetRouterRackRating.check(pinion,
        rack, demand.peakForcePerMotorN * RESERVE, tooth.flankNormalN);
      catalogueRack = rackRating;
      if (!rackRating.passes)
        failures.push("rack: manufacturer feed-force rating including preload and mounting derating");
      final outputTorque = demand.peakForcePerMotorN * radius / rack.n("efficiency") + rotating * ACCELERATION / radius;
      final continuousOutput = (CUTTING_N + DRAG_N) / input.motors * radius / rack.n("efficiency");
      final bearingRadial = tooth.radialBearingN + preload.preload() * RESERVE;
      reducerLoads = {
        peakOutputNm: outputTorque,
        ratedOutputNm: continuousOutput,
        axialN: tooth.axialN,
        radialN: bearingRadial,
        preloadN: preload.preload(),
        requiredPreloadN: tooth.separatingN
      };
      if (outputTorque * RESERVE > reducer.n("peakOutputTorque")) failures.push("reducer: peak output torque");
      if (continuousOutput * RESERVE > reducer.n("ratedOutputTorque")) failures.push("reducer: rated output torque");
      if (tooth.axialN > reducer.n("axialLoad")) failures.push("reducer: axial bearing load");
      if (bearingRadial > reducer.n("radialLoad")) failures.push("reducer: radial bearing load including preload");
      if (!preload.resists(tooth.separatingN)) failures.push("preload: separating force at reserved peak acceleration");
      final rackCompliance = RackDriveSizing.compliance(pinion, rack, reducer, preload);
      compliance = rackCompliance;
      final axisStiffness = rackCompliance.stiffnessNPerM * input.motors;
      final cuttingError = (CUTTING_N + DRAG_N) / axisStiffness + rackCompliance.backlashM;
      final acceleratingError = demand.peakForcePerMotorN
        * RESERVE / rackCompliance.stiffnessNPerM + rackCompliance.backlashM;
      accuracy = {
        axisStiffnessNPerM: axisStiffness,
        cuttingAndReversalM: cuttingError,
        reservedAccelerationAndReversalM: acceleratingError,
        cuttingDriveBudgetM: 0.0001,
        accelerationDriveBudgetM: 0.0002,
        idealDriveOnlyHz: Math.sqrt(axisStiffness / mass.kg) / (2 * Math.PI),
        hingeComplianceFraction: rackCompliance.hingeMPerN / (1 / rackCompliance.stiffnessNPerM),
        halfHingeStiffnessHz: Math.sqrt(input.motors
          / (1 / rackCompliance.stiffnessNPerM + rackCompliance.hingeMPerN) / mass.kg) / (2 * Math.PI),
        tenPercentHeavierHz: Math.sqrt(axisStiffness / (1.1 * mass.kg)) / (2 * Math.PI)
      };
      if (cuttingError > 0.0001) failures.push("rack drive: 0.1 mm cutting/reversal budget");
      if (acceleratingError > 0.0002) failures.push("rack drive: 0.2 mm reserved acceleration/reversal budget");
      // HTD proposal: 20 T input, ratio-matched output, 5 mm pitch, 300 mm spans.
      // Assumed EA=100 kN; no supplier belt power/tooth or packaging qualification.
      final beltSpring = RackDriveSizing.beltCompliance(radius, 20 * ratio * 0.005 / (2 * Math.PI), 0.3, 100000);
      final baseBeltCompliance = RackDriveSizing.compliance(pinion, rack, null, preload, beltSpring);
      final drivenRadius = 20 * ratio * 0.005 / (2 * Math.PI);
      final beltCompliance = baseBeltCompliance with {
        backlashM: baseBeltCompliance.backlashM + radius * TimingBelt.toothClearance(HTD5M) / 1000 / drivenRadius
      };
      belt = {
        series: beltCompliance,
        axialRigidityN: 100000,
        freeSpanM: 0.3,
        inputTeeth: 20,
        outputTeeth: 20 * ratio,
        drivenPitchDiameterMm: 2 * drivenRadius * 1000,
        toothCapacityQualified: false,
        packagingQualified: false
      };
    }
    if (vertical) {
      final screw = cast(machine.component("screwZ"), LeadScrew);
      final nut = cast(machine.component("screwZNut"), LeadScrewNut);
      final critical = screw.criticalSpeed(Fixed, Free) * 60 / (2 * Math.PI);
      final root = screw.thread.rootDiameter() / 1000;
      final length = screw.totalLength / 1000;
      final buckling = Math.PI * Math.PI * 210e9 * Math.PI * Math.pow(root, 4) / 64 / (4 * length * length);
      final brake = motorPart.motorBrakeSpec();
      if (critical < demand.motorRpm) failures.push("Z screw: fixed/free critical speed");
      if (buckling < demand.peakForcePerMotorN * RESERVE) failures.push("Z screw: fixed/free Euler buckling");
      if (brake == null || brake.holdingTorque()
        < input.gravityForceN * radius * RESERVE) {
        failures.push("Z brake: static holding torque");
      }
      screwReport = {
        nominalMm: screw.thread.screwDiameter,
        rootMm: screw.thread.rootDiameter(),
        lengthMm: screw.totalLength,
        criticalRpm: critical,
        bucklingN: buckling,
        stiffnessNPerM: screw.supportedStiffness(nut) * 1000,
        backlashM: nut.backlash() / 1000,
        alternative20CriticalRpm: critical * 17 / 13,
        alternative20BucklingN: buckling * Math.pow(17.0 / 13, 4),
        requested15MMinRpm: 15000 / screw.thread.lead,
        selectedRapidMmPerMinute: machine.routerSpec.rapidZMmPerMinute,
        brakeHoldingNm: brake?.holdingTorque() ?? 0,
        requiredBrakeNm: input.gravityForceN * radius * RESERVE
      };
    }
    final alternatives:Array<RouterDriveAlternative> = [];
    if (axis == "y") {
      alternatives.push({
        selection: "dual 400 W Y, unchanged mechanical load",
        mountingQualified: false,
        demand: LinearDriveSizing.demand(input, ServoMotor.model("GENERIC-HV-SERVO-400W").rating)
      });
    }
    if (axis == "x") {
      final original = input with {
        metresPerRadian: radius / 5,
        rotaryInertiaKgM2: rotating / 25 + inputInertia
      };
      alternatives.push({
        selection: "original 400 W X at 5:1",
        demand: LinearDriveSizing.demand(original, ServoMotor.model("GENERIC-HV-SERVO-400W").rating)
      });
    }
    return {
      axis: axis,
      movingMassKg: mass.kg,
      movingMembers: mass.members,
      motor: rating.designation,
      input: input,
      motorRatings: {
        ratedNm: rating.ratedTorque,
        peakNm: rating.peakTorque,
        ratedRpm: rating.ratedSpeed * 60 / (2 * Math.PI),
        maxRpm: rating.maxSpeed * 60 / (2 * Math.PI),
        rotorInertiaKgM2: rating.rotorInertia
      },
      rotatingOutputInertiaKgM2: rotating,
      demand: demand,
      alternatives: alternatives,
      torqueUtilizationWithReserve: {
        peak: demand.peakNm * RESERVE / rating.peakTorque,
        rms: demand.rmsNm * RESERVE / rating.ratedTorque,
        sustained: demand.sustainedNm * RESERVE / rating.ratedTorque
      },
      driveAccuracy: accuracy,
      catalogueRack: catalogueRack,
      tooth: toothReport,
      reducer: reducerLoads,
      compliance: compliance,
      beltAlternative: belt,
      screw: screwReport,
      failures: failures
    };
  }
  /** User-approved representative drive class, not supplier-qualified ratings.
   * Current-loop lower sweep endpoint and worst assumed rotor inertia; the
   * structural error policy is optimised separately.
   */
  public static function assumedDriveJerk(machine:SheetRouter, axis:String):{motorJerk:Float, source:String} {
    final row = report(machine, axis);
    final input = row.input;
    final rated = row.motorRatings.ratedNm, peak = row.motorRatings.peakNm, rpm = row.motorRatings.ratedRpm;
    if (Math.abs(rated * rpm * 2 * Math.PI / 60 - 750)
      > 1e-6) {
      throw "Router jerk assumptions require the stated 750 W servo class";
    }
    final rotor = Math.max(row.motorRatings.rotorInertiaKgM2, 1.5e-4), q = input.metresPerRadian;
    final reflected = input.massKg / input.motors * q * q;
    final effective = rotor + (reflected + input.rotaryInertiaKgM2) / input.efficiency;
    final sustained = (input.cuttingForceN
      + input.dragForceN + input.gravityForceN) / input.motors * q / input.efficiency + input.rotaryDragNm;
    final headroom = peak - sustained - effective * input.acceleration / q;
    if (!(headroom > 0)) throw "Router drive has no peak torque headroom at the SR4 load";
    final slew = 2 * Math.PI * 1000 * Math.min(0.1 * rated, headroom);
    return {
      motorJerk: slew / effective,
      source: 'OM-R1 assumed 400 V-class, 750 W, 80 frame low-inertia AC drive: current loop 1 kHz (1-3 kHz sweep), '
        + '10% rated torque lag allocation, rotor max(stated,1.5e-4) kg m^2; '
        + 'SR4 axis ' + axis + ' mass ' + input.massKg + ' kg, '
        + input.motors + ' nominal equal shares at ' + input.acceleration + ' m/s^2, ' + 'effective inertia '
        + effective
        + ' kg m^2, torque ramp ' + slew + ' Nm/s; ' + 'unselected/unmeasured; replace after drive selection and SR6-C'
    };
  }

  public static function applyDriveJerkAssumptions(machine:SheetRouter):Void {
    final caps = [for (axis in ["x", "y", "z"]) assumedDriveJerk(machine, axis)];
    final model = materia.cad.modeling.AssemblyModel();
    machine.addTo(model, "");
    final definition = model.definition("sheet-router-drive-jerk");
    var count = 0;
    if (definition.actuators == null) throw "Router position drives are missing";
    for (drive in definition.actuators) {
      final axis = switch drive.id {
        case "motorX":
          0;
        case "motorYLeft", "motorYRight":
          1;
        case "motorZ":
          2;
        case _:
          -1;
      };
      if (axis < 0) continue;
      final ratio = drive.gearRatio == null ? 1.0 : Math.abs(drive.gearRatio);
      if (!Math.isFinite(ratio) || ratio <= 0) throw "Router jerk needs a finite nonzero drive ratio";
      machine.setJointJerkLimit(drive.joint,
        caps[axis].motorJerk / ratio,
        caps[axis].source + '; motor/joint ratio ' + ratio);
      count++;
    }
    if (count != 4) throw "Router jerk assumptions require its four named position drives";
  }

  public static function main():Void {
    final reports:Array<{workY:Float, axes:Array<RouterAxisSizing>}> = [];
    for (length in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(length));
      final axes:Array<RouterAxisSizing> = [];
      for (axis in ["z", "x", "y"]) {
        final row = report(machine, axis);
        axes.push(row);
        println("SR4 Y=" + length + " " + axis + " mass=" + row.movingMassKg + " kg peak="
          + row.demand.peakNm + " Nm RMS=" + row.demand.rmsNm + " Nm failures="
          + materia.project.CanonicalJson.write(row.failures));
        _ = std.io.Stdio.stdout().flush();
      }
      reports.push({workY: length, axes: axes});
    }
    var output = std.process.Environment.variable("SHEET_ROUTER_SIZING_OUTPUT");
    if (output == null) output = "build/sheet-router-sr4";
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.writeText(output + "/sizing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        basis: "assumed preliminary screening, not supplier qualification",
        loadSharing: "equal nominal Y motor shares; eccentric guide reactions/yaw loads remain SR5",
        duty: "100 mm loaded out-and-back, triangular/trapezoidal ramps, 1 s powered dwell; conservative magnitudes for acceleration and deceleration",
        exclusions: [
          "Structural/rail/bolted-joint compliance and eccentric Y-side reactions (SR5)",
          "Actual servo following error and tuning",
          "Gear fillet, fatigue life, lubrication, heat treatment and misalignment factors",
          "Screw supplier DN/life and support/coupling load ratings",
          "Belt tooth capacity and packaging"
        ],
        choices: {
          reduction: "planetary: higher elastic stiffness than the specified EA=100 kN belt proposal; existing 80 mm housing vs 159/239 mm belt output pulleys",
          z: "1610 with 200 mm travel, 390 mm fixed/free shaft and 750 W braked servo at 10 m/min"
        },
        reserve: RESERVE,
        cuttingN: CUTTING_N,
        acceleration: ACCELERATION,
        variants: reports
      }),
      "  ")).unwrap();
  }
}
