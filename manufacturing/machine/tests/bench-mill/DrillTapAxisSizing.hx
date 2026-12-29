import MillAxisSizing.AxisDuty;
import materia.machine.assembly.MachineAssembly;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.SfsFamilyData;

/** The smallest servo that carries one screw's duty with the reserve. */
typedef DriveMotorChoice = {
  motor:String,
  watts:Int,
  rmsNm:Float,
  peakNm:Float,
  inertiaRatio:Float,
  motorRpm:Float,
  holdingNm:Float
};

/** One catalogue screw screened on an axis; `motor` is null when no servo carries it. */
typedef ScrewCandidate = {
  screw:String,
  lead:Float,
  diameter:Float,
  screwRpm:Float,
  criticalRpm:Float,
  dn:Float,
  meanLoadN:Float,
  l10Hours:Float,
  stiffnessNPerUm:Float,
  deflectionMm:Float,
  screwPass:Bool,
  motor:Null<DriveMotorChoice>,
  pass:Bool
};

/** An axis's screened screws and the one with the smallest passing servo, null when none passes. */
typedef AxisDriveScreen = {
  axis:String,
  root:String,
  movingMassKg:Float,
  travelMm:Float,
  bearingSpanMm:Float,
  vertical:Bool,
  counterbalanced:Bool,
  candidates:Array<ScrewCandidate>,
  chosen:Null<ScrewCandidate>
};

/** DT3 axis-drive screen for the drill-tap configuration: high-lead SFS screws (pinned spec sheet) against the
 * Leadshine catalogue, with the drill-tap's own moving masses (4th axis and part on X, the cross-slide on Y, the
 * direct-drive head on Z). Same torque, inertia and RMS model as `MillAxisSizing`, at the drill-tap targets.
 */
class DrillTapAxisSizing {
  /** Drill-tap targets (requirements.json): 30 m/min rapids at 5 m/s²; aluminium feeds; study cutting load and drag. */
  public static final DUTY:AxisDuty = {
    rapidMmMin: DrillTapLayout.RAPID_MM_MIN,
    feedMmMin: 6000,
    acceleration: DrillTapLayout.ACCELERATION,
    cuttingN: MillAxisSizing.CUTTING_N,
    guideDragN: MillAxisSizing.GUIDE_DRAG_N
  };
  /** Point-to-point move of a drill-tap cycle. */
  public static inline final STROKE:Float = 100;
  /** Screw beyond the bearing centres, both ends together (coupling end, journals), for its rotating inertia. */
  public static inline final SCREW_ENDS:Float = 150;
  /** Standard ball screw d·n limit (catalogue-typical; high-speed nuts allow more). */
  public static inline final DN_LIMIT:Float = 70000;
  public static inline final LIFE_HOURS:Float = 20000;
  /** Axial deflection allowed at the nut under the cutting load, nut at the far end (assumed share of the DT10 budget). */
  public static inline final DEFLECTION_LIMIT:Float = 0.010;
  /** Seal friction left on Z when a pneumatic cylinder carries the head's weight. */
  public static inline final COUNTERBALANCE_FRICTION:Float = 80;
  static inline final G = 9.80665;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  /** A screw and its nut row between bearing centres `span` apart: race root at nominal minus one ball, as for SFU. */
  static function screw(model:String, span:Float):LeadScrew {
    final n = SfsFamilyData.nut(model);
    return LeadScrew(LeadScrewThread(Ball, n.diameter, n.lead, 1, RightHand, n.diameter - n.ball),
      span + SCREW_ENDS, model);
  }

  /** Axial stiffness at the nut, N/µm: the shaft's root section over the whole bearing `span` (the nut at its far end,
   * conservatively), in series with the nut; the support bearings are not counted. */
  public static function axialStiffness(model:String, span:Float):Float {
    final nut = SfsFamilyData.nut(model);
    final root = Math.PI * Math.pow(nut.diameter - nut.ball, 2) / 4;
    final shaft = root * LeadScrew.YOUNGS_MODULUS / 1e6 / span / 1000;
    return 1 / (1 / shaft + 1 / nut.stiffness);
  }

  /** Bearing-centre spans of the placed X, Y and Z drives in the drill-tap assembly `a`. */
  public static function spans(a:MachineAssembly):{x:Float, y:Float, z:Float} {
    final p = a.solvedPoses();
    function between(fixed:String, floating:String, axis:String):Float {
      final f = p.get(fixed);
      final g = p.get(floating);
      if (f == null || g == null) throw 'Drill-tap drive supports $fixed / $floating are not placed';
      return Math.abs(if (axis == "x") f.x - g.x else if (axis == "y") f.y - g.y else f.z - g.z);
    }
    return {
      x: between("xyStage/fixedBearingX", "xyStage/floatingBearingX", "x"),
      y: between("xyStage/fixedBearingY", "xyStage/floatingBearingY", "y"),
      z: between("zAxis/fixedBearing", "zAxis/floatingBearing", "z")
    };
  }

  /** `counterbalanced`: a cylinder carries the weight on a vertical axis, leaving its seal friction. */
  static function screen(axis:String, a:MachineAssembly, root:String, travel:Float, span:Float, vertical:Bool,
      counterbalanced:Bool = false):AxisDriveScreen {
    final mass = MillAxisSizing.movingMass(a, root);
    final rows:Array<ScrewCandidate> = [];
    final gravity = if (vertical)(if (counterbalanced) COUNTERBALANCE_FRICTION else mass * G) else 0.0;
    for (model in SfsFamilyData.models()) {
      final nut = SfsFamilyData.nut(model);
      final s = screw(model, span);
      final q = nut.lead / 1000 / (2 * Math.PI);
      final efficiency = LeadScrewThread.BALL_EFFICIENCY;
      // Solid steel shaft at the race root about its own axis, over its whole length.
      final r = (nut.diameter - nut.ball) / 2000;
      final length = s.totalLength / 1000;
      final rotary = Math.PI * LeadScrew.DENSITY * r * r * r * r * length / 2;
      final critical = s.criticalSpeed(Fixed, Simple, span) * 60 / (2 * Math.PI);
      final screwRpm = DUTY.rapidMmMin / nut.lead;
      final dn = nut.diameter * screwRpm;
      final mechanics = {
        mass: mass,
        q: q,
        efficiency: efficiency,
        rotary: rotary,
        gravity: gravity,
        drag: 0.0
      };
      // Cubic-mean axial load over the cycle phases, for an L10 life at that load.
      final probe = MillAxisSizing.demand(mechanics, 1e-5, STROKE, DUTY);
      var cubes = 0.0;
      var revs = 0.0;
      for (p in probe.phases) {
        final force = Math.max(1, (p.torqueUpperBoundNm) * efficiency / q);
        final turns = p.motorRpm / 60 * p.seconds;
        cubes += force * force * force * turns;
        revs += turns;
      }
      // Axial force is taken back from each phase's torque bound, so it is conservative (it carries the rotary inertia too).
      final mean = revs > 0 ? Math.pow(cubes / revs, 1 / 3) : 1;
      final life = Math.pow(nut.dynamicLoad / mean, 3) * 1e6 / (revs / probe.cycleSeconds) / 3600;
      final stiffness = axialStiffness(model, span);
      final deflection = DUTY.cuttingN / stiffness / 1000;
      final screwOk = screwRpm <= critical && dn <= DN_LIMIT && life >= LIFE_HOURS && deflection <= DEFLECTION_LIMIT;
      var best:Null<DriveMotorChoice> = null;
      for (name in LeadshineServo.catalog().designations()) {
        final motor = LeadshineServo.model(name);
        final rating = motor.rating;
        if (vertical && !motor.spec.brake) continue;
        final d = MillAxisSizing.demand(mechanics, rating.rotorInertia, STROKE, DUTY);
        final ok = d.rmsNm * MillAxisSizing.RESERVE <= rating.ratedTorque
          && d.peakNm * MillAxisSizing.RESERVE <= rating.peakTorque
          && d.maximumRpm <= rating.ratedSpeed * 60 / (2 * Math.PI)
          && d.inertiaRatio <= MillAxisSizing.INERTIA_RATIO_TARGET;
        if (ok && (best == null || motor.spec.watts < best.watts)) {
          best = {
            motor: name,
            watts: motor.spec.watts,
            rmsNm: d.rmsNm,
            peakNm: d.peakNm,
            inertiaRatio: d.inertiaRatio,
            motorRpm: d.maximumRpm,
            holdingNm: gravity * q * MillAxisSizing.RESERVE
          };
        }
      }
      rows.push({
        screw: model,
        lead: nut.lead,
        diameter: nut.diameter,
        screwRpm: screwRpm,
        criticalRpm: critical,
        dn: dn,
        meanLoadN: mean,
        l10Hours: life,
        stiffnessNPerUm: stiffness,
        deflectionMm: deflection,
        screwPass: screwOk,
        motor: best,
        pass: screwOk && best != null
      });
    }
    var chosen:Null<ScrewCandidate> = null;
    var chosenWatts = 0;
    for (row in rows) {
      final motor = row.motor;
      if (!row.pass || motor == null) continue;
      if (chosen == null || motor.watts < chosenWatts
        || (motor.watts == chosenWatts && row.diameter > chosen.diameter)) {
        chosen = row;
        chosenWatts = motor.watts;
      }
    }
    return {
      axis: axis,
      root: root,
      movingMassKg: mass,
      travelMm: travel,
      bearingSpanMm: span,
      vertical: vertical,
      counterbalanced: counterbalanced,
      candidates: rows,
      chosen: chosen
    };
  }

  /** The screw and servo chosen for `screen`'s axis, or null when none passes. */
  public static function chosenDrive(screen:AxisDriveScreen):Null<{screw:ScrewCandidate, motor:DriveMotorChoice}> {
    final screw = screen.chosen;
    if (screw == null) return null;
    final motor = screw.motor;
    return motor == null ? null : {screw: screw, motor: motor};
  }

  /** The X, Y and Z screens (Z counterbalanced) for the drill-tap assembly `a`. */
  public static function select(l:DrillTapLayout, a:MachineAssembly):Array<AxisDriveScreen> {
    final c = l.capacity;
    final s = spans(a);
    return [
      screen("x", a, "xyStage/blockX0", c.xTravel, s.x, false),
      screen("y", a, "xyStage/blockY0", c.yTravel, s.y, false),
      screen("z", a, "zAxis/blockLeftLower", c.zTravel + l.toolChangeHeight, s.z, true, true)
    ];
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final c = l.capacity;
    final a = DrillTapStudy.build(l);
    final z = c.zTravel + l.toolChangeHeight;
    final axes = select(l, a);
    final unbalanced = screen("z", a, "zAxis/blockLeftLower", z, spans(a).z, true);
    check(axes[1].movingMassKg > axes[0].movingMassKg, "Y carries the X stage and the 4th axis");
    check(axes[0].movingMassKg > l.indexer.number("mass"), "X carries the 4th axis");
    for (axis in axes) {
      final drive = chosenDrive(axis);
      final label = '${axis.axis}: some SFS screw and Leadshine servo meet 30 m/min at 5 m/s²';
      check(drive != null, label);
      if (drive == null) throw label;
      final chosen = drive.screw;
      final motor = drive.motor;
      println('${axis.axis.toUpperCase()}: ${Math.round(axis.movingMassKg)} kg moving; ${chosen.screw} (lead ${chosen.lead}) at '
        + '${Math.round(chosen.screwRpm)} rpm, critical ${Math.round(chosen.criticalRpm)}, L10 ${Math.round(chosen.l10Hours)} h, '
        + '${Math.round(chosen.deflectionMm * 1000)} um under the cut; '
        + '${motor.motor} RMS ${motor.rmsNm.roundTo(2)} N m, inertia ratio ${motor.inertiaRatio.roundTo(1)}');
    }
    final heavy = chosenDrive(unbalanced);
    final balanced = chosenDrive(axes[2]);
    if (heavy != null) {
      println('Z without a counterbalance: ${heavy.motor.motor}, RMS '
        + '${heavy.motor.rmsNm.roundTo(2)} N m');
    }
    check(heavy == null || (balanced != null && heavy.motor.watts > balanced.motor.watts),
      "The counterbalance lets Z use a smaller servo");
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/axis-sizing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT3 screen; screw supports, nut brackets and motor mounts not yet placed",
        duty: DUTY,
        strokeMm: STROKE,
        spansMm: spans(a),
        dnLimit: DN_LIMIT,
        lifeHours: LIFE_HOURS,
        reserve: MillAxisSizing.RESERVE,
        inertiaRatioTarget: MillAxisSizing.INERTIA_RATIO_TARGET,
        deflectionLimitMm: DEFLECTION_LIMIT,
        counterbalanceFrictionN: COUNTERBALANCE_FRICTION,
        source: "tools/suppliers/sfs-reference.json; Leadshine catalogue",
        axes: axes,
        zWithoutCounterbalance: unbalanced
      }), "  ")).unwrap();
    println('Drill-tap axis sizing: $assertions assertions');
  }
}
