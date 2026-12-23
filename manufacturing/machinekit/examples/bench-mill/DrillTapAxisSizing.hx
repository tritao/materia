import machinekit.assembly.MachineAssembly;
import machinekit.motion.*;
import MillAxisSizing.AxisDuty;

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
  public static inline var STROKE:Float = 100;
  /** Screw beyond the bearing centres, both ends together (coupling end, journals), for its rotating inertia. */
  public static inline var SCREW_ENDS:Float = 150;
  /** Standard ball screw d·n limit (catalogue-typical; high-speed nuts allow more). */
  public static inline var DN_LIMIT:Float = 70000;
  public static inline var LIFE_HOURS:Float = 20000;
  /** Axial deflection allowed at the nut under the cutting load, nut at the far end (assumed share of the DT10 budget). */
  public static inline var DEFLECTION_LIMIT:Float = 0.010;
  /** Seal friction left on Z when a pneumatic cylinder carries the head's weight. */
  public static inline var COUNTERBALANCE_FRICTION:Float = 80;
  static inline var G = 9.80665;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  /** A screw and its nut row between bearing centres `span` apart: race root at nominal minus one ball, as for SFU. */
  static function screw(model:String, span:Float):LeadScrew {
    var n = SfsFamilyData.nut(model);
    return new LeadScrew(new LeadScrewThread(Ball, n.diameter, n.lead, 1, RightHand, n.diameter - n.ball),
      span + SCREW_ENDS, model);
  }

  /** Axial stiffness at the nut, N/µm: the shaft's root section over the whole bearing `span` (the nut at its far end,
	 * conservatively), in series with the nut; the support bearings are not counted. */
  public static function axialStiffness(model:String, span:Float):Float {
    var nut = SfsFamilyData.nut(model), root = Math.PI * Math.pow(nut.diameter - nut.ball, 2) / 4;
    var shaft = root * LeadScrew.YOUNGS_MODULUS / 1e6 / span / 1000;
    return 1 / (1 / shaft + 1 / nut.stiffness);
  }

  /** Bearing-centre spans of the placed X, Y and Z drives in the drill-tap assembly `a`. */
  public static function spans(a:MachineAssembly):{x:Float, y:Float, z:Float} {
    var p = a.solvedPoses();
    function between(fixed:String, floating:String, axis:String):Float {
      var f = p.get(fixed), g = p.get(floating);
      if (f == null || g == null) throw 'Drill-tap drive supports $fixed / $floating are not placed';
      return Math.abs(axis == "x" ? f.x - g.x : axis == "y" ? f.y - g.y : f.z - g.z);
    }
    return {
      x: between("xyStage/fixedBearingX", "xyStage/floatingBearingX", "x"),
      y: between("xyStage/fixedBearingY", "xyStage/floatingBearingY", "y"),
      z: between("zAxis/fixedBearing", "zAxis/floatingBearing", "z")
    };
  }

  /** `counterbalanced`: a cylinder carries the weight on a vertical axis, leaving its seal friction. */
  static function screen(axis:String, a:MachineAssembly, root:String, travel:Float, span:Float, vertical:Bool,
      counterbalanced:Bool = false):Dynamic {
    var mass = MillAxisSizing.movingMass(a, root), rows:Array<Dynamic> = [];
    var gravity = vertical ? (counterbalanced ? COUNTERBALANCE_FRICTION : mass * G) : 0.0;
    for (model in SfsFamilyData.models()) {
      var nut = SfsFamilyData.nut(model), s = screw(model, span);
      var q = nut.lead / 1000 / (2 * Math.PI), efficiency = LeadScrewThread.BALL_EFFICIENCY;
      // Solid steel shaft at the race root about its own axis, over its whole length.
      var r = (nut.diameter - nut.ball) / 2000, length = s.totalLength / 1000;
      var rotary = Math.PI * LeadScrew.DENSITY * r * r * r * r * length / 2;
      var critical = s.criticalSpeed(Fixed, Simple, span) * 60 / (2 * Math.PI);
      var screwRpm = DUTY.rapidMmMin / nut.lead, dn = nut.diameter * screwRpm;
      // Cubic-mean axial load over the cycle phases, for an L10 life at that load.
      var probe = MillAxisSizing.demand(mass, q, efficiency, rotary, 1e-5, gravity, 0, STROKE, DUTY),
        cubes = 0.0,
        revs = 0.0;
      for (p in probe.phases) {
        var force = Math.max(1, (p.torqueUpperBoundNm) * efficiency / q), turns = p.motorRpm / 60 * p.seconds;
        cubes += force * force * force * turns;
        revs += turns;
      }
      // Axial force is taken back from each phase's torque bound, so it is conservative (it carries the rotary inertia too).
      var mean = revs > 0 ? Math.pow(cubes / revs, 1 / 3) : 1;
      var life = Math.pow(nut.dynamicLoad / mean, 3) * 1e6 / (revs / probe.cycleSeconds) / 3600;
      var stiffness = axialStiffness(model, span), deflection = DUTY.cuttingN / stiffness / 1000;
      var screwOk = screwRpm <= critical && dn <= DN_LIMIT && life >= LIFE_HOURS && deflection <= DEFLECTION_LIMIT;
      var best:Null<Dynamic> = null;
      for (name in LeadshineServo.catalog().designations()) {
        var motor = LeadshineServo.model(name), rating = motor.rating;
        if (vertical && !motor.spec.brake) continue;
        var d = MillAxisSizing.demand(mass, q, efficiency, rotary, rating.rotorInertia, gravity, 0, STROKE, DUTY);
        var ok = d.rmsNm * MillAxisSizing.RESERVE <= rating.ratedTorque
          && d.peakNm * MillAxisSizing.RESERVE <= rating.peakTorque
          && d.maximumRpm <= rating.ratedSpeed * 60 / (2 * Math.PI)
          && d.inertiaRatio <= MillAxisSizing.INERTIA_RATIO_TARGET;
        if (ok && (best == null || motor.spec.watts < best.watts))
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
    var passing = rows.filter(row -> row.pass);
    var chosen:Null<Dynamic> = null;
    for (row in passing) if (chosen == null || row.motor.watts < chosen.motor.watts
      || (row.motor.watts == chosen.motor.watts && row.diameter > chosen.diameter)) chosen = row;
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

  /** The X, Y and Z screens (Z counterbalanced) for the drill-tap assembly `a`. */
  public static function select(l:DrillTapLayout, a:MachineAssembly):Array<Dynamic> {
    var c = l.capacity, s = spans(a);
    return [
      screen("x", a, "xyStage/blockX0", c.xTravel, s.x, false),
      screen("y", a, "xyStage/blockY0", c.yTravel, s.y, false),
      screen("z", a, "zAxis/blockLeftLower", c.zTravel + l.toolChangeHeight, s.z, true, true)
    ];
  }

  public static function main():Void {
    var l = new DrillTapLayout(), c = l.capacity, a = DrillTapStudy.build(l);
    var z = c.zTravel + l.toolChangeHeight;
    var axes = select(l, a);
    var unbalanced = screen("z", a, "zAxis/blockLeftLower", z, spans(a).z, true);
    check(axes[1].movingMassKg > axes[0].movingMassKg, "Y carries the X stage and the 4th axis");
    check(axes[0].movingMassKg > l.indexer.number("mass"), "X carries the 4th axis");
    for (axis in axes) {
      check(axis.chosen != null, '${axis.axis}: some SFS screw and Leadshine servo meet 30 m/min at 5 m/s²');
      var chosen = axis.chosen;
      println('${axis.axis.toUpperCase()}: ${Math.round(axis.movingMassKg)} kg moving; ${chosen.screw} (lead ${chosen.lead}) at '
        + '${Math.round(chosen.screwRpm)} rpm, critical ${Math.round(chosen.criticalRpm)}, L10 ${Math.round(chosen.l10Hours)} h, '
        + '${Math.round(chosen.deflectionMm * 1000)} um under the cut; '
        + '${chosen.motor.motor} RMS ${Math.round(chosen.motor.rmsNm * 100) / 100} N m, inertia ratio ${Math.round(chosen.motor.inertiaRatio * 10) / 10}');
    }
    if (unbalanced.chosen != null) println('Z without a counterbalance: ${unbalanced.chosen.motor.motor}, RMS '
      + '${Math.round(unbalanced.chosen.motor.rmsNm * 100) / 100} N m');
    check(unbalanced.chosen == null || unbalanced.chosen.motor.watts > axes[2].chosen.motor.watts,
      "The counterbalance lets Z use a smaller servo");
    var dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machinekit/examples/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/axis-sizing.json", std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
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
