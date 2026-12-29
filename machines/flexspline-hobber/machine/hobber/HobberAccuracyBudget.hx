package hobber;

import materia.gear.GearSpec;
import materia.gear.Iso1328;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

/** A linear axis as the budget needs it: its sealed scale and the distance from the scale's line to the hob centre (Abbe offset). */
class AccuracyAxis {
  public var id:String = "";
  public var scale:String = "";
  /** Scale accuracy, +- micrometres over its measuring length (catalogue). */
  public var accuracyUm:Float = 0;
  public var measuringLengthMm:Float = 0;
  /** Distance across the travel from the scale's line to the hob centre, mm (model, `HobberScales` poses). */
  public var abbeMm:Float = 0;
  /** Distance along the travel from the reading head's centre to the hob centre, mm. */
  public var steelLoopMm:Float = 0;
  /** Distance along the travel from the scale housing's start to the work axis, mm. */
  public var castLoopMm:Float = 0;
  public function new() {}
}

/** A runout or form bound read from a part's `PrecisionErrors` facet. */
class AccuracyRunout {
  public var part:String = "";
  public var quantity:String = "";
  public var micrometres:Float = 0;
  public var basis:String = "";
  public function new() {}
}

/**
 * Everything the budget reads from the machine and the process, plus the assumptions that the model does not hold. Each assumed
 * default carries its basis in `HobberAccuracyBudget.build`'s rows; the adapter (`HobberAccuracyChecks`) fills the model values.
 */
class HobberAccuracyInputs {
  public var spec:GearSpec;
  /** Pressure angle, radians. */
  public var pressureAngle:Float = 20 * Math.PI / 180;
  /** Hob lead angle at its pitch cylinder, radians (the A swivel sets the hob axis to it). */
  public var hobLeadAngle:Float = 0.0096;
  public var hobStarts:Int = 1;
  public var hobRpm:Float = 2984;
  public var axes:Array<AccuracyAxis> = [];

  /** Guide pitch/yaw/roll error over the travel, arcseconds (assumed: no rail class in the catalogue). */
  public var guideAngleArcsec:Float = 5.0;
  /** Share of the Abbe error left after the controller's tilt table is loaded (assumed). */
  public var compensationResidual:Float = 0.2;
  /** Rail running parallelism / straightness over the full stroke, micrometres (assumed, precision-class rail). */
  public var straightnessUm:Float = 3.0;
  public var strokeMm:Float = 200;

  /** Temperature difference between the scale/work loop and the hob side during a cut cycle, kelvin (assumed). */
  public var deltaKelvin:Float = 1.0;
  public var alphaSteel:Float = 11.7e-6;
  public var alphaCast:Float = 12.0e-6;

  /** HB10 radial and tangential reference peaks and the table's reaction torque bound (quoted, not re-derived). */
  public var radialForceN:Float = 16.989670571379065;
  public var tangentialForceN:Float = 46.7;
  public var tableTorqueNm:Float = 1.49;

  /** Radial stiffness at the hob of the cartridge nose (assumed), outboard support (model), table (model), N/um. */
  public var noseStiffness:Float = 50.0;
  public var outboardStiffness:Float = 100.0;
  public var tableRadialStiffness:Float = 100.0;
  /**
   * Column sole tilt about the carriage's travel axis, N m/rad, and the hob's height above the sole, mm. The value is the C3D10 FE of the CAD X carriage
   * (`fem/results/carriage.json`, XC 2026-11-07): four corner sole patches on a rigid master,
   * four block pads held in z, bolts-only rib interface. No adhesive stiffness credit.
   * The LM0 one-piece value10.3445 MN m/rad remains in LINEAR_MODULE_BASELINE.json.
   */
  public var soleTilt:Float = HobberFeResults.CARRIAGE_SOLE_TILT_NM_PER_RAD;
  /**
   * Hob tip displacement per newton of cutting force through the Z saddle plate, um/N: the FE of the 13 mm milled plate (`fem/saddle_fem.py`) with the head on the
   * eRob seat, the four blocks held at their bolt patches: 100 N at the hob moves the tip 5.68 um beyond the weight alone (seat tilt 346-377 kN m/rad about y; 21.1 um
   * with the 36.7 kg head's weight, which is a constant offset the first-article trim absorbs). Taken for the radial force too (the FE load is along the cut, down).
   */
  public var saddleTipCompliance:Float = 0.05676;
  public var hobHeightMm:Float = 300.0;
  /** Compliance of everything not listed (column, casting, rail blocks) as a multiple of the listed compliance (assumed). */
  public var unlistedCompliance:Float = 1.0;

  /** The purchased table's values by name (`RotaryAxisSpec`) and their bases. */
  public var table:Map<String, Float> = Map();
  public var tableBasis:Map<String, String> = Map();
  public var tablePivotMm:Float = 100;

  /** A swivel: output encoder accuracy and repeatability (arcsec, catalogue), torsional stiffness (assumed), hob's lever about A (mm). */
  public var aAbsoluteArcsec:Float = 15;
  public var aRepeatArcsec:Float = 7;
  public var aTorsionStiffness:Float = 2.0e4;
  public var aLeverMm:Float = 10;
  /** Half the length of the hob's engagement along its axis, mm (assumed): the cutting force acts this far off the A axis, which passes through the hob centre. */
  public var aEngagementMm:Float = 10;

  /** B master encoder: accuracy (arcsec), counts per revolution. */
  public var bAccuracyArcsec:Float = 40;
  public var bCounts:Float = 524288;
  /** Electronic gearbox: unknown delay (us), cycle period (us), B speed ripple fraction. */
  public var syncDelayUs:Float = 1.0;
  public var cyclePeriodUs:Float = 250.0;
  public var bSpeedRipple:Float = 0.005;

  /**
   * C table position loop and smoothness (the tracking-error model, `HobberAccuracyBudget.trackingTerms`). The C table is position-controlled and follows the
   * B encoder, so what reaches the gear is the loop's tracking error: disturbance torque / dynamic stiffness at the disturbance frequency.
   * Loop: standard cascade, PI velocity (bandwidth `cLoopVelocityHz`, gain Kv = J w_v, integral corner w_v / `cIntegralRatio`) inside a P position loop
   * (Kp = w_v / `cPositionRatio`); no delay, no structural mode (assumed; a vendor drive tuned to these would reach about this). Typical direct-drive
   * table drives run 100-200 Hz velocity bandwidth.
   */
  public var cLoopVelocityHz:Float = 100;
  public var cPositionRatio:Float = 4;
  public var cIntegralRatio:Float = 10;
  /** Mandrel, part and clamp inertia added to the table's rotor/platen inertia, kg m2 (assumed: a 100 mm steel mandrel and part, ~2 kg). */
  public var cLoadInertia:Float = 0.01;
  /** Torque ripple at 1x revolution (current offset/gain error, commutation), as a fraction of the table's continuous torque (assumed typical direct-drive value; the RFQ asks for it); 2x and 3x revolution at 1/2 and 1/4 of it. */
  public var cTorqueRipple:Float = 0.002;
  /** Share of the HB10 table reaction torque that varies at the hob's gash-pass frequency (assumed). */
  public var cCutRippleShare:Float = 0.3;
  /** Gashes (flutes) of the hob: the cutting force repeats at this many times the hob revolution (set from the hob design). */
  public var hobGashes:Int = 12;
  /** Share of the B speed ripple left in the C reference after the master's velocity feedforward (assumed; 1.0 would be no feedforward). */
  public var cFeedforwardResidual:Float = 0.05;
  /** Frequency of the B speed ripple, in B revolutions (assumed, once per B revolution). */
  public var bRippleOrder:Float = 1;

  /** Mandrel (workholding): eccentricity amplitude, clamped roundness, band expansion variation, micrometres. */
  public var mandrelEccentricityUm:Float = 1.5;
  public var mandrelRoundnessUm:Float = 1.5;
  public var mandrelBandVariationUm:Float = 3.0;

  /** Runout and profile bounds of the hob chain (hob, arbor, outboard support, spindle bearings). */
  public var runouts:Array<AccuracyRunout> = [];
  public function new(spec:GearSpec) this.spec = spec;
}

typedef AccuracyContributorSpec = {
  final id:String;
  final group:String;
  final value:Float;
  final unit:String;
  final basis:String;
  final note:String;
  final sensitivity:String;
  final impact:Array<Float>;
  final size:Float;
  final improve:String;
}

typedef TrackingTermSpec = {
  final id:String;
  final kind:String;
  final basis:String;
  final amplitude:Float;
  final angle:Float;
  final order:Float;
  final frequencyHz:Float;
  final stiffness:Float;
  final note:String;
  final improve:String;
  final toothPass:Bool;
}

typedef AccuracyResultSpec = {
  final contributors:Array<AccuracyContributor>;
  final compensated:Bool;
  final rss:Array<Float>;
  final worst:Array<Float>;
  final sizeRss:Float;
  final sizeWorst:Float;
  final limitTarget:Array<Float>;
  final limitFiner:Array<Float>;
  final classRss:Array<Null<Int>>;
  final classWorst:Array<Null<Int>>;
  final equivalentRss:Array<Float>;
  final equivalentWorst:Array<Float>;
}

private typedef AccuracyRowSpec = {
  final id:String;
  final group:String;
  final value:Float;
  final unit:String;
  final basis:String;
  final note:String;
  final sensitivity:String;
  @:optional final fp:Float;
  @:optional final fP:Float;
  @:optional final fR:Float;
  @:optional final fA:Float;
  @:optional final fB:Float;
  @:optional final size:Float;
  final improve:String;
}

/** One error source: its value and basis, how it maps to each gear parameter, and what would improve it. */
class AccuracyContributor {
  public final id:String;
  public final group:String;
  public final value:Float;
  public final unit:String;
  /** Catalog, Model (value read from the machine), Stated (quoted in the docs), Derived or Assumed. */
  public final basis:String;
  public final note:String;
  public final sensitivity:String;
  /** Bound on fp, Fp, Fr, Falpha, Fbeta from this source alone, micrometres. */
  public final impact:Array<Float>;
  /** Tooth thickness (size) effect, micrometres; not an ISO 1328 parameter (set by the first-article trim). */
  public final size:Float;
  public final improve:String;
  /** Rows that share one physical cause (the four hob-chain axial runouts) are ranked together by root sum of squares. */
  public var family:String;
  public function new(spec:AccuracyContributorSpec) {
    id = spec.id;
    group = spec.group;
    value = spec.value;
    unit = spec.unit;
    basis = spec.basis;
    note = spec.note;
    sensitivity = spec.sensitivity;
    impact = spec.impact;
    size = spec.size;
    improve = spec.improve;
    family = spec.id;
  }
}

/** One smoothness disturbance of the C table as position error: its torque (or encoder error), harmonic order, frequency, loop stiffness there, and angle amplitude. */
class TrackingTerm {
  public final id:String;
  public final kind:String;
  public final basis:String;
  /** Disturbance amplitude: N m (arcsec for the interpolation term). */
  public final amplitude:Float;
  public final angle:Float;
  public final order:Float;
  public final frequencyHz:Float;
  public final stiffness:Float;
  public final note:String;
  public final improve:String;
  public final toothPass:Bool;
  public function new(spec:TrackingTermSpec) {
    id = spec.id;
    kind = spec.kind;
    basis = spec.basis;
    amplitude = spec.amplitude;
    angle = spec.angle;
    order = spec.order;
    frequencyHz = spec.frequencyHz;
    stiffness = spec.stiffness;
    note = spec.note;
    improve = spec.improve;
    toothPass = spec.toothPass;
  }
}

class AccuracyResult {
  public final contributors:Array<AccuracyContributor>;
  public final compensated:Bool;
  /** Per parameter (`HobberAccuracyBudget.PARAMETERS`): root-sum-square and worst-case (sum) totals, micrometres. */
  public final rss:Array<Float>;
  public final worst:Array<Float>;
  public final sizeRss:Float;
  public final sizeWorst:Float;
  /** ISO class limits at the target class and one finer, micrometres. */
  public final limitTarget:Array<Float>;
  public final limitFiner:Array<Float>;
  /** Integer class (null: worse than 11) and fractional equivalent class from the unrounded formula, for the RSS and worst totals. */
  public final classRss:Array<Null<Int>>;
  public final classWorst:Array<Null<Int>>;
  public final equivalentRss:Array<Float>;
  public final equivalentWorst:Array<Float>;
  public function new(spec:AccuracyResultSpec) {
    contributors = spec.contributors;
    compensated = spec.compensated;
    rss = spec.rss;
    worst = spec.worst;
    sizeRss = spec.sizeRss;
    sizeWorst = spec.sizeWorst;
    limitTarget = spec.limitTarget;
    limitFiner = spec.limitFiner;
    classRss = spec.classRss;
    classWorst = spec.classWorst;
    equivalentRss = spec.equivalentRss;
    equivalentWorst = spec.equivalentWorst;
  }
}

/**
 * Analytic accuracy budget of the flexspline hobber for the reference gear (FRAME_PLAN, MACHINE_DESIGN "Accuracy budget").
 *
 * Every error source is a row with its value, basis, sensitivity to the gear parameters and the bound it puts on each. A bound is the
 * largest value of the parameter that source alone can produce (peak to peak for Fp, Fr and the form parameters, as the standard defines
 * them). Totals are the root sum of squares (expected, independent sources) and the plain sum (every source at its bound at once).
 * The class is read against `materia.gear.Iso1328`, which implements the tolerance formulas of ISO 1328-1:2013 (class 5 base values from the
 * module and reference diameter, times the square root of 2 per class step). The reference part (m 0.3) is below the standard's module
 * range (m >= 0.5), so those classes are extrapolated, as everywhere in this repository.
 *
 * The budget is untrimmed: static offsets (size, a constant helix error) can be cut by a first-article trim; they are listed as bounds.
 * Nothing here is a simulation of a cut. The hobbing error budget (`materia.stock.hobbing.errors`) runs the cut; this one ranks the machine.
 */
class HobberAccuracyBudget {
  public static final PARAMETERS:ReadonlyArray<String> = ["fp", "Fp", "Fr", "Falpha", "Fbeta"];
  /** ISO 1328 class the machine is gated on. PLAN.md HB12: "the reference flexspline grades ISO 5-6 on every parameter"; the gate is class 6. */
  public static inline final TARGET_CLASS = 6;
  static inline final ARC = Math.PI / 648000;

  static function r2(v:Float):Float return v.roundTo(2);
  static function r3(v:Float):Float return v.roundTo(3);

  static function rowOf(list:Array<AccuracyContributor>, row:AccuracyRowSpec):Void {
    list.push(AccuracyContributor({
      id: row.id,
      group: row.group,
      value: row.value,
      unit: row.unit,
      basis: row.basis,
      note: row.note,
      sensitivity: row.sensitivity,
      impact: [
        row.fp ?? 0.0,
        row.fP ?? 0.0,
        row.fR ?? 0.0,
        row.fA ?? 0.0,
        row.fB ?? 0.0
      ],
      size: row.size ?? 0.0,
      improve: row.improve
    }));
  }

  static function tv(inputs:HobberAccuracyInputs, name:String):Float {
    final v = inputs.table.get(name);
    if (v == null) throw "table value missing: " + name;
    return v;
  }

  static function tb(inputs:HobberAccuracyInputs, name:String):String {
    final v = inputs.tableBasis.get(name);
    if (v == null) throw "table basis missing: " + name;
    return v;
  }

  static function axis(inputs:HobberAccuracyInputs, id:String):Null<AccuracyAxis> {
    for (a in inputs.axes) {
      if (a.id == id) return a;
    }
    return null;
  }

  static function runoutRows(inputs:HobberAccuracyInputs, list:Array<AccuracyContributor>, sinA:Float,
      cosA:Float):Void {
    for (u in inputs.runouts) {
      final partIsHob = u.part == "hob";
      final before = list.length;
      final where = partIsHob ? "hob" : u.part;
      if (u.quantity == "radialRunout") {
        rowOf(list, {
          id: where + ".radialRunout",
          group: "B hob chain",
          value: u.micrometres,
          unit: "um TIR",
          basis: u.basis,
          note: "part facet PrecisionErrors, " + u.part,
          sensitivity: "profile: radial depth change times sin(alpha) = " + r3(sinA)
            + " per um (one hob tooth per work tooth: the pattern repeats each tooth, so no pitch error)",
          fA: u.micrometres * sinA,
          improve: "Better arbor and outboard coaxiality (grind the arbor on its own bearings, indicate the hob on the machine and tap it true), or re-grind the hob on its arbor"
        });
      } else if (u.quantity == "axialRunout") {
        rowOf(list, {
          id: where + ".axialRunout",
          group: "B hob chain",
          value: u.micrometres,
          unit: "um TIR",
          basis: u.basis,
          note: "part facet PrecisionErrors, " + u.part,
          sensitivity: "profile: axial flank shift times cos(alpha) = " + r3(cosA) + " per um",
          fA: u.micrometres * cosA,
          improve: "Square the hob's clamping faces to the arbor (lap the shoulder, ground spacer), indicate the hob face on the machine and shim it true; spindle bearing preload and a lower-runout cartridge grade"
        });
      } else if (u.quantity == "profileError" && partIsHob) {
        rowOf(list, {
          id: "hob.profileError",
          group: "B hob chain",
          value: u.micrometres,
          unit: "um",
          basis: u.basis,
          note: "part facet PrecisionErrors, hob",
          sensitivity: "profile: copied one to one onto the flank",
          fA: u.micrometres,
          improve: "Hob accuracy grade AA (DIN 3968) or a ground carbide hob"
        });
      }
      if (list.length > before) {
        list[list.length - 1].family = if (u.quantity == "radialRunout") "hob chain radial runout" else if (u.quantity
          == "axialRunout") "hob chain axial runout" else "hob profile error";
      }
    }
  }

  /** The rows. `compensated`: the controller's tilt table is loaded, so the Abbe error of the linear axes is left at its residual share. */
  public static function build(inputs:HobberAccuracyInputs, compensated:Bool):Array<AccuracyContributor> {
    final spec = inputs.spec;
    final list:Array<AccuracyContributor> = [];
    final r = spec.pitchRadius();
    final z = spec.teeth;
    final b = spec.faceWidth;
    final a = inputs.pressureAngle;
    final sinA = Math.sin(a);
    final cosA = Math.cos(a);
    final tan2 = 2 * Math.tan(a);
    final um = 1000.0;
    final theta = inputs.guideAngleArcsec * ARC;
    final omegaB = inputs.hobRpm * 2 * Math.PI / 60;
    final perToothIndex = Math.abs(Math.sin(Math.PI / z));

    // ---- Linear axes -------------------------------------------------------------------------------------------------------------
    final gx = "X radial depth";
    final gy = "Y hob shift";
    final gz = "Z feed";
    final x = axis(inputs, "X");
    final y = axis(inputs, "Y");
    final zz = axis(inputs, "Z");
    if (x != null) {
      rowOf(list, {
        id: "X.scale",
        group: gx,
        value: x.accuracyUm,
        unit: "um (+-)",
        basis: "Catalog",
        note: x.scale + ", accuracy over its measuring length " + r2(x.measuringLengthMm) + " mm",
        sensitivity: "size: tooth thickness 2 tan(alpha) = " + r3(tan2)
          + " per um of radial error; static during the finish pass, so no class parameter",
        size: tan2 * x.accuracyUm,
        improve: "Trim the first article (X offset); a +-3 um scale is already the best catalogue grade"
      });
      final abbe = x.abbeMm * theta * um * (compensated ? inputs.compensationResidual : 1.0);
      rowOf(list, {
        id: compensated ? "X.abbe(compensated)" : "X.abbe(uncompensated)",
        group: gx,
        value: abbe,
        unit: "um",
        basis: "Assumed",
        note: "Abbe offset " + r2(x.abbeMm) + " mm (model, scale line to hob centre) x guide angle "
          + inputs.guideAngleArcsec + "\" (assumed, no rail class in the catalogue)"
          + (compensated ? " x " + inputs.compensationResidual + " residual after the tilt table (assumed)" : ""),
        sensitivity: "size: 2 tan(alpha) x offset x angle",
        size: tan2 * abbe,
        improve: "Load the pitch/yaw tilt table (x-compensate-tilt procedure); measure the real guide error"
      });
      final thermal = (inputs.alphaSteel * x.steelLoopMm + inputs.alphaCast * x.castLoopMm) * inputs.deltaKelvin
        * um;
      rowOf(list, {
        id: "X.thermal",
        group: gx,
        value: thermal,
        unit: "um",
        basis: "Assumed",
        note: "frame: steel " + r2(x.steelLoopMm) + " mm (head to hob) x " + inputs.alphaSteel * 1e6
          + " um/m/K plus mineral cast " + r2(x.castLoopMm) + " mm (scale start to work axis) x "
          + inputs.alphaCast * 1e6 + " um/m/K, over " + inputs.deltaKelvin
          + " K (assumed: shop drift plus spindle heat during a cut cycle and between trims)",
        sensitivity: "size: 2 tan(alpha) x growth; "
          + r3((inputs.alphaSteel * x.steelLoopMm + inputs.alphaCast * x.castLoopMm) * um) + " um per K",
        size: tan2 * thermal,
        improve: "Thermal control: stable shop (+-0.5 K), spindle warm-up before the trim, a temperature-compensated X (frame sensor), or a trim every part"
      });
      rowOf(list, {
        id: "X.screw",
        group: gx,
        value: 0,
        unit: "um",
        basis: "Derived",
        note: "not counted: the scale closes the X loop; the screw's growth and the servo's positioning drop out",
        sensitivity: "none while the scale loop is closed",
        improve: ""
      });
      rowOf(list, {
        id: "X.roll",
        group: gx,
        value: inputs.guideAngleArcsec,
        unit: "arcsec",
        basis: "Assumed",
        note: "roll of the X carriage about its travel tilts the hob axis about X; not measured by the scale or the tilt table, rail class assumed",
        sensitivity: "helix: face width x angle = " + r3(b * ARC * um) + " um per arcsec",
        fB: b * theta * um,
        improve: "Rail grade and a two-rail spread; measure roll with a level at commissioning"
      });
    }
    if (y != null) {
      rowOf(list, {
        id: "Y.scale",
        group: gy,
        value: y.accuracyUm,
        unit: "um (+-)",
        basis: "Catalog",
        note: y.scale + ", accuracy over its measuring length " + r2(y.measuringLengthMm) + " mm",
        sensitivity: "none for the class: a hob shift moves along the hob axis, so the tooth phase moves with it and the blank follows; its radial share is the lead angle x tan2a",
        size: tan2 * Math.sin(inputs.hobLeadAngle) * y.accuracyUm,
        improve: ""
      });
      final abbeY = y.abbeMm * theta * um * (compensated ? inputs.compensationResidual : 1.0);
      rowOf(list, {
        id: compensated ? "Y.abbe(compensated)" : "Y.abbe(uncompensated)",
        group: gy,
        value: abbeY,
        unit: "um",
        basis: "Assumed",
        note: "Abbe offset " + r2(y.abbeMm) + " mm (model) x guide angle " + inputs.guideAngleArcsec + "\" (assumed)"
          + (compensated ? " x " + inputs.compensationResidual + " residual (assumed)" : ""),
        sensitivity: "size: 2 tan(alpha) x sin(lead angle " + r3(inputs.hobLeadAngle * 180 / Math.PI) + " deg)",
        size: tan2 * Math.sin(inputs.hobLeadAngle) * abbeY,
        improve: "Tilt table"
      });
    }
    if (zz != null) {
      rowOf(list, {
        id: "Z.scale",
        group: gz,
        value: zz.accuracyUm,
        unit: "um (+-)",
        basis: "Catalog",
        note: zz.scale + ", accuracy over its measuring length " + r2(zz.measuringLengthMm) + " mm",
        sensitivity: "none for a spur gear: Z only places the 8 mm band along the face; the flank line runs along Z",
        improve: ""
      });
      final abbeZ = zz.abbeMm * theta * um * (compensated ? inputs.compensationResidual : 1.0);
      rowOf(list, {
        id: compensated ? "Z.abbe(compensated)" : "Z.abbe(uncompensated)",
        group: gz,
        value: abbeZ,
        unit: "um",
        basis: "Assumed",
        note: "Abbe offset " + r2(zz.abbeMm) + " mm (model) x guide angle " + inputs.guideAngleArcsec + "\" (assumed)"
          + (compensated ? " x " + inputs.compensationResidual + " residual (assumed)" : ""),
        sensitivity: "none for a spur gear (Z position only places the band)",
        improve: ""
      });
      rowOf(list, {
        id: "Z.tilt",
        group: gz,
        value: inputs.guideAngleArcsec,
        unit: "arcsec",
        basis: "Assumed",
        note: "angular error of the Z saddle about X tilts the hob axis (the tilt table corrects the position, not the orientation); rail class assumed",
        sensitivity: "helix: face width x angle = " + r3(b * ARC * um) + " um per arcsec",
        fB: b * theta * um,
        improve: "Rail grade; trim A against it at the first article"
      });
      final line = inputs.straightnessUm * Math.min(1.0, b / inputs.strokeMm);
      rowOf(list, {
        id: "Z.straightness",
        group: gz,
        value: inputs.straightnessUm,
        unit: "um over " + r2(inputs.strokeMm) + " mm",
        basis: "Assumed",
        note: "rail running parallelism (precision class, assumed) shared linearly over the " + r2(b)
          + " mm band; not seen by the Z scale",
        sensitivity: "flank line: radial change x sin(alpha) = " + r3(sinA),
        fB: line * sinA,
        improve: "Rail straightness grade; scrape or shim the rail seat"
      });
    }

    // ---- Structural deflection under cutting load --------------------------------------------------------------------------------
    final kHob = inputs.noseStiffness + inputs.outboardStiffness;
    final tilt = Math.pow(LengthUnit.mmToMetres(inputs.hobHeightMm), 2) / inputs.soleTilt * 1e6;
    final compliance = (1 / kHob + 1 / inputs.tableRadialStiffness + tilt + inputs.saddleTipCompliance)
      * (1 + inputs.unlistedCompliance);
    final deflection = inputs.radialForceN * compliance;
    rowOf(list, {
      id: "structure.radial",
      group: "Structure under load",
      value: deflection,
      unit: "um",
      basis: "Assumed",
      note: "radial force " + r2(inputs.radialForceN) + " N (HB10 peak) / [hob side nose " + inputs.noseStiffness
        + " N/um (assumed) + outboard " + inputs.outboardStiffness + " N/um (model); table "
        + inputs.tableRadialStiffness + " N/um (model); column sole tilt " + r3(inputs.soleTilt / 1e6)
        + " MN m/rad over " + r2(inputs.hobHeightMm) + " mm (FE of the CAD carriage); Z saddle plate "
        + r3(inputs.saddleTipCompliance) + " um/N at the hob tip (FE)]"
        + " x (1 + " + inputs.unlistedCompliance + " for the unlisted casting, column and blocks, assumed)",
      sensitivity: "size: 2 tan(alpha) x deflection; flank line: the force changes along the 8 mm band, x sin(alpha) = "
        + r3(sinA),
      fB: deflection * sinA,
      size: tan2 * deflection,
      improve: "Stiffer hob side (cartridge nose stiffness, two-sided outboard), a thicker Z saddle plate (the saddle is now the largest listed structural term), FE of the column and rails to replace the assumed unlisted share"
    });
    final rollTilt = tv(inputs, "momentStiffness");
    if (rollTilt > 0) {
      final angle = inputs.radialForceN * LengthUnit.mmToMetres(inputs.tablePivotMm) / rollTilt;
      rowOf(list, {
        id: "table.tilt",
        group: "Structure under load",
        value: angle * 1e6,
        unit: "urad",
        basis: tb(inputs, "momentStiffness"),
        note: "radial force x pivot depth " + r2(inputs.tablePivotMm) + " mm / moment stiffness "
          + rollTilt + " N m/rad",
        sensitivity: "helix: face width x tilt",
        fB: b * angle * um,
        improve: "Moment stiffness of the table bearing (vendor)"
      });
    }
    final aAngle = inputs.tangentialForceN * LengthUnit.mmToMetres(inputs.aLeverMm) / inputs.aTorsionStiffness;
    rowOf(list, {
      id: "A.torsion",
      group: "A swivel",
      value: aAngle * 1e6,
      unit: "urad",
      basis: "Assumed",
      note: "cutting force " + r2(inputs.tangentialForceN) + " N (load study peak) x lever " + r2(inputs.aLeverMm)
        + " mm about A (hob centre offset from the A axis (model) plus " + r2(inputs.aEngagementMm)
        + " mm of engagement half-length, assumed) / torsional stiffness " + inputs.aTorsionStiffness
        + " N m/rad (assumed: strain-wave size class, not in the maker data we hold; brake holding path unknown)",
      sensitivity: "helix: face width x angle",
      fB: b * aAngle * um,
      improve: "Torsional stiffness and brake rigidity from ZeroErr; trim A at the first article against the load"
    });
    final fC = cSpeedHz(inputs);
    final kRev = loopStiffness(inputs, inputs.cLoopVelocityHz, fC);
    final dTorque = inputs.tableTorqueNm / kRev;
    rowOf(list, {
      id: "C.reaction",
      group: "C table",
      value: dTorque * 1e6,
      unit: "urad",
      basis: "Derived",
      note: "table torque bound " + inputs.tableTorqueNm + " N m (HB10), varying once per revolution (" + r3(fC)
        + " Hz), / loop dynamic stiffness there "
        + r2(kRev) + " N m/rad (" + inputs.cLoopVelocityHz + " Hz velocity loop, assumed)",
      sensitivity: "pitch: 2 r x angle",
      fP: 2 * r * dTorque * um,
      improve: "Feedforward of the load torque from B torque; higher loop bandwidth"
    });

    // ---- Rotary axes ------------------------------------------------------------------------------------------------------------
    final gc = "C table";
    function harmonic(id:String, basis:String, amplitude:Float, order:Float, note:String, improve:String):Void {
      rowOf(list, {
        id: id,
        group: gc,
        value: amplitude / ARC,
        unit: "arcsec",
        basis: basis,
        note: note,
        sensitivity: "pitch: Fp = 2 r x angle = " + r3(2 * r * um * ARC)
          + " um per arcsec; fp = Fp x |sin(order x pi / z)| for order " + order,
        fp: 2 * r * amplitude * Math.abs(Math.sin(order * Math.PI / z)) * um,
        fP: 2 * r * amplitude * um,
        improve: improve
      });
    }
    harmonic("C.accuracy", tb(inputs, "absoluteAccuracy"), tv(inputs, "absoluteAccuracy"), 4,
      "table positioning accuracy (catalogue), assumed order 4: encoder error is read by the loop, so it is not rejected",
      "Calibrate the table (error map in the controller)");
    final rep = tv(inputs, "repeatability");
    rowOf(list, {
      id: "C.repeatability",
      group: gc,
      value: rep / ARC,
      unit: "arcsec",
      basis: tb(inputs, "repeatability"),
      note: "table repeatability (catalogue); acts tooth to tooth",
      sensitivity: "pitch: fp = Fp = 2 r x angle",
      fp: 2 * r * rep * um,
      fP: 2 * r * rep * um,
      improve: "Direct-drive table with a finer encoder; repeatability is the floor for fp"
    });
    for (t in trackingTerms(inputs, inputs.cLoopVelocityHz)) {
      final note = t.note + "; " + r3(t.frequencyHz) + " Hz at " + r2(fC * 60) + " rpm" + (t.stiffness > 0
        ? ", dynamic stiffness " + r2(t.stiffness) + " N m/rad (loop " + inputs.cLoopVelocityHz + " Hz)" : "");
      if (t.toothPass) {
        // Every hob facet cuts every tooth at the same C phase (order = gashes x z aliases to zero): no pitch error, a ripple on the flank normal (u cos(alpha)).
        rowOf(list, {
          id: t.id,
          group: gc,
          value: t.angle / ARC,
          unit: "arcsec",
          basis: t.basis,
          note: note,
          sensitivity: "profile: tangential ripple r x angle x cos(alpha), repeats on every tooth (no pitch error)",
          fA: r * t.angle * um * cosA,
          improve: t.improve
        });
      } else {
        harmonic(t.id, t.basis, t.angle, t.order, note, t.improve);
      }
    }
    final omegaC = 2 * Math.PI * fC;
    final kp = 2 * Math.PI * inputs.cLoopVelocityHz / inputs.cPositionRatio;
    final wf = 2 * Math.PI * inputs.bRippleOrder * inputs.hobRpm / 60;
    final lag = omegaC * inputs.bSpeedRipple / Math.max(kp, wf) * inputs.cFeedforwardResidual;
    rowOf(list, {
      id: "C.trackLag",
      group: gc,
      value: lag / ARC,
      unit: "arcsec",
      basis: "Assumed",
      note: "B speed ripple " + inputs.bSpeedRipple * 100 + " % (assumed) at " + r2(inputs.bRippleOrder * inputs.hobRpm
        / 60) + " Hz reaches the C reference as speed variation; the position loop (Kp " + r2(kp)
        + " 1/s) follows it with lag omega_C x ripple / max(Kp, w) = "
        + r2(omegaC * inputs.bSpeedRipple / Math.max(kp, wf) / ARC) + "\" without feedforward, x "
        + inputs.cFeedforwardResidual + " left after the master's velocity feedforward (assumed)",
      sensitivity: "pitch: 2 r x angle; order " + inputs.bRippleOrder * z + " per revolution",
      fp: 2 * r * lag * um,
      fP: 2 * r * lag * um,
      improve: "Velocity feedforward from the B master; faster cycle"
    });
    final runout = tv(inputs, "radialRunout") * um;
    rowOf(list, {
      id: "C.radialRunout",
      group: gc,
      value: runout,
      unit: "um TIR",
      basis: tb(inputs, "radialRunout"),
      note: "table radial runout (total, periodic plus non-repeatable); the teeth are cut about the table axis, the bore datum is eccentric to it",
      sensitivity: "runout and pitch about the bore: Fr = Fp = TIR; fp = TIR x sin(pi/z)",
      fp: runout * perToothIndex,
      fP: runout,
      fR: runout,
      improve: "Table bearing runout grade; tap the mandrel in on the table"
    });
    final comp = 2 * inputs.radialForceN / inputs.tableRadialStiffness;
    rowOf(list, {
      id: "C.radialCompliance",
      group: gc,
      value: comp,
      unit: "um",
      basis: "Assumed",
      note: "radial force " + r2(inputs.radialForceN) + " N / table radial stiffness " + inputs.tableRadialStiffness
        + " N/um (model, assumed) x 2 (force 0 to peak and back)",
      sensitivity: "runout: Fr = Fp = value",
      fp: comp * perToothIndex,
      fP: comp,
      fR: comp,
      improve: "Table radial stiffness (vendor)"
    });

    final ga = "A swivel";
    rowOf(list, {
      id: "A.setting",
      group: ga,
      value: inputs.aAbsoluteArcsec,
      unit: "arcsec (+-)",
      basis: "Catalog",
      note: "eRob output encoder absolute accuracy " + inputs.aAbsoluteArcsec + "\" (repeatability "
        + inputs.aRepeatArcsec + "\"), model PrecisionErrors; the hob axis is set to the lead angle",
      sensitivity: "helix: Fbeta = face width x setting error = " + r3(b * ARC * um) + " um per arcsec",
      fB: b * inputs.aAbsoluteArcsec * ARC * um,
      improve: "Trim A at the first article (leaves the " + inputs.aRepeatArcsec
        + "\" repeatability); a dial-indicator check of the hob axis against the work axis"
    });

    final gb = "B spindle and sync";
    final bAtC = inputs.bAccuracyArcsec * ARC * inputs.hobStarts / z;
    rowOf(list, {
      id: "B.encoder",
      group: gb,
      value: inputs.bAccuracyArcsec,
      unit: "arcsec",
      basis: "Assumed",
      note: "B master encoder accuracy over a revolution, assumed (" + inputs.bCounts + " counts = "
        + r2(1296000 / inputs.bCounts) + "\" per count; MACHINE_DESIGN example 40\")",
      sensitivity: "pitch: the error reaches C divided by z/starts = " + z / inputs.hobStarts
        + "; Fp = fp = 2 r x angle x starts/z",
      fp: 2 * r * bAtC * um,
      fP: 2 * r * bAtC * um,
      improve: "Not limiting; no action"
    });
    final tau = omegaB * inputs.syncDelayUs * 1e-6 * inputs.hobStarts / z;
    rowOf(list, {
      id: "sync.delay",
      group: gb,
      value: inputs.syncDelayUs,
      unit: "us",
      basis: "Assumed",
      note: "unknown delay between the B sample and the C command (distributed-clock jitter, assumed 1 us) at "
        + r2(inputs.hobRpm) + " rpm",
      sensitivity: "pitch: 2 r x omega_B x delay x starts/z = " + r3(2 * r * um * omegaB * 1e-6 * inputs.hobStarts / z)
        + " um per us (1 ms uncompensated = 47 um, PLAN.md)",
      fp: 2 * r * tau * um,
      fP: 2 * r * tau * um,
      improve: "Timestamped B sample with fixed compensated latency"
    });
    final ripple = omegaB * inputs.cyclePeriodUs * 1e-6 * inputs.bSpeedRipple * inputs.hobStarts / z;
    rowOf(list, {
      id: "sync.loop",
      group: gb,
      value: inputs.cyclePeriodUs,
      unit: "us cycle",
      basis: "Assumed",
      note: "cycle " + inputs.cyclePeriodUs + " us (4 kHz, assumed) x B speed ripple " + inputs.bSpeedRipple * 100
        + " % (assumed), no feedforward credit",
      sensitivity: "pitch: lag changes with the ripple; 2 r x omega_B x Ts x ripple x starts/z",
      fp: 2 * r * ripple * um,
      fP: 2 * r * ripple * um,
      improve: "Feedforward extrapolation of the master; faster cycle"
    });
    runoutRows(inputs, list, sinA, cosA);

    // ---- Workholding --------------------------------------------------------------------------------------------------------------
    final gw = "Workholding";
    final ecc = 2 * inputs.mandrelEccentricityUm;
    rowOf(list, {
      id: "mandrel.eccentricity",
      group: gw,
      value: inputs.mandrelEccentricityUm,
      unit: "um amplitude",
      basis: "Model",
      note: "clamped mandrel eccentricity (ExpandingMandrel), TIR = 2 x amplitude",
      sensitivity: "runout and pitch about the bore: Fr = Fp = TIR; fp = TIR x sin(pi/z)",
      fp: ecc * perToothIndex,
      fP: ecc,
      fR: ecc,
      improve: "Tap the mandrel in on the table and hold 1 um; mandrel grind-after-mount"
    });
    rowOf(list, {
      id: "mandrel.roundness",
      group: gw,
      value: inputs.mandrelRoundnessUm,
      unit: "um",
      basis: "Model",
      note: "clamped sleeve roundness; the cup copies it at 0.95 um/um",
      sensitivity: "runout: Fr = 0.95 x roundness",
      fR: 0.95 * inputs.mandrelRoundnessUm,
      improve: "Sleeve roundness grade"
    });
    rowOf(list, {
      id: "mandrel.bandExpansion",
      group: gw,
      value: inputs.mandrelBandVariationUm,
      unit: "um",
      basis: "Model",
      note: "expansion variation over the tooth band; flank-line effect 0.34 x (ExpandingMandrel)",
      sensitivity: "flank line: 0.34 x variation",
      fB: 0.34 * inputs.mandrelBandVariationUm,
      improve: "Press-length margin; uniform contact pressure"
    });
    return list;
  }

  /** Totals, classes and limits for one list of rows. */
  public static function summarise(inputs:HobberAccuracyInputs, rows:Array<AccuracyContributor>,
      compensated:Bool):AccuracyResult {
    final n = PARAMETERS.length;
    final rss = [];
    final worst = [];
    final cls:Array<Null<Int>> = [];
    final clw:Array<Null<Int>> = [];
    final eqr = [];
    final eqw = [];
    final lt = [];
    final lf = [];
    final spec = inputs.spec;
    for (p in 0...n) {
      var s2 = 0.0;
      var s1 = 0.0;
      for (c in rows) {
        s2 += c.impact[p] * c.impact[p];
        s1 += c.impact[p];
      }
      rss.push(Math.sqrt(s2));
      worst.push(s1);
      final name = PARAMETERS[p];
      cls.push(Iso1328.grade(spec, name, Math.sqrt(s2)));
      clw.push(Iso1328.grade(spec, name, s1));
      final base = Iso1328.tolerance(spec, name, 5, false);
      eqr.push(equivalent(Math.sqrt(s2), base));
      eqw.push(equivalent(s1, base));
      lt.push(Iso1328.tolerance(spec, name, TARGET_CLASS));
      lf.push(Iso1328.tolerance(spec, name, TARGET_CLASS - 1));
    }
    var sz2 = 0.0;
    var sz1 = 0.0;
    for (c in rows) {
      sz2 += c.size * c.size;
      sz1 += c.size;
    }
    return AccuracyResult({
      contributors: rows,
      compensated: compensated,
      rss: rss,
      worst: worst,
      sizeRss: Math.sqrt(sz2),
      sizeWorst: sz1,
      limitTarget: lt,
      limitFiner: lf,
      classRss: cls,
      classWorst: clw,
      equivalentRss: eqr,
      equivalentWorst: eqw
    });
  }

  /** Fractional class: the ISO step is 2^(1/2) per class, class 5 at `base`. */
  public static function equivalent(value:Float, base:Float):Float {
    if (value <= 0) return 0;
    return 5 + 2 * Math.log(value / base) / Math.log(2);
  }

  public static function run(inputs:HobberAccuracyInputs,
      compensated:Bool = true):AccuracyResult return summarise(inputs, build(inputs, compensated), compensated);

  /** One ranked cause: rows of one family combined by root sum of squares. */
  public static function families(result:AccuracyResult):Array<AccuracyContributor> {
    final names:Array<String> = [];
    final out:Array<AccuracyContributor> = [];
    for (c in result.contributors) {
      final at = names.indexOf(c.family);
      if (at < 0) {
        names.push(c.family);
        out.push(c);
      } else {
        final first = out[at];
        final members = [for (d in result.contributors) if (d.family == c.family) d];
        final impact = [for (p in 0...PARAMETERS.length) {
          var s2 = 0.0;
          for (d in members) s2 += d.impact[p] * d.impact[p];
          Math.sqrt(s2);
        }];
        var sz = 0.0;
        for (d in members) sz += d.size * d.size;
        final merged = AccuracyContributor({
          id: c.family,
          group: first.group,
          value: 0,
          unit: "",
          basis: first.basis,
          note: members.length + " rows: " + [for (d in members) d.id].join(", "),
          sensitivity: first.sensitivity,
          impact: impact,
          size: Math.sqrt(sz),
          improve: first.improve
        });
        out[at] = merged;
      }
    }
    return out;
  }

  /** The share of the target class limit one row uses on its worst parameter, and that parameter. */
  public static function share(c:AccuracyContributor, limits:Array<Float>):{fraction:Float, parameter:String} {
    var best = 0.0, name = "";
    for (p in 0...PARAMETERS.length) {
      final f = c.impact[p] / limits[p];
      if (f > best) {
        best = f;
        name = PARAMETERS[p];
      }
    }
    return {fraction: best, parameter: name};
  }

  /** Causes (families) ranked by their share of the target class limit, largest first. */
  public static function ranked(result:AccuracyResult):Array<AccuracyContributor> {
    final rows = families(result);
    rows.sort((a, b) -> {
      final fa = share(a, result.limitTarget).fraction, fb = share(b, result.limitTarget).fraction;
      return if (fa > fb) -1 else if (fa < fb) 1 else 0;
    });
    return rows;
  }

  /** Gate: the parameters whose predicted (RSS) class is worse than `TARGET_CLASS`; empty means the budget passes. */
  public static function failures(result:AccuracyResult):Array<String> {
    final out = [];
    for (p in 0...PARAMETERS.length) {
      final c = result.classRss[p];
      if (c == null || c > TARGET_CLASS) {
        out.push(PARAMETERS[p] + ": predicted class " + (c == null
          ? "worse than 11" : '$c') + " (" + r2(result.rss[p]) + " um against the class " + TARGET_CLASS
          + " limit " + result.limitTarget[p] + " um)");
      }
    }
    return out;
  }

  /** C table speed under the electronic gearbox, Hz: hob revolutions per second x starts / teeth. */
  public static function cSpeedHz(inputs:HobberAccuracyInputs):Float return inputs.hobRpm / 60 * inputs.hobStarts
    / inputs.spec.teeth;

  /** Total inertia of the C axis, kg m2. */
  public static function cInertia(inputs:HobberAccuracyInputs):Float return tv(inputs,
    "rotorInertia") + inputs.cLoadInertia;

  /** Torque constant from the table's continuous torque and current, N m/A rms (the table's own `torqueConstant` row has the same basis). */
  public static function torqueConstant(inputs:HobberAccuracyInputs):Float return tv(inputs,
    "continuousTorque") / tv(inputs, "continuousCurrent");

  /** Disturbance torque to position (dynamic stiffness) and encoder error to position (transmission) of the cascade, at `hz`: the denominator J s^2 + Kv (1 + wi/s)(s + Kp) and numerator Kv (1 + wi/s)(s + Kp). */
  static function loopTerms(inputs:HobberAccuracyInputs, velocityHz:Float, hz:Float):{
    stiffness:Float,
    transmission:Float
  } {
    final j = cInertia(inputs),
      wv = 2 * Math.PI * velocityHz,
      kv = j * wv,
      kp = wv / inputs.cPositionRatio,
      wi = wv / inputs.cIntegralRatio,
      w = 2 * Math.PI * Math.max(hz, 1e-6);
    final nr = kv * (kp + wi), ni = kv * (w - wi * kp / w);
    final dr = nr - j * w * w, di = ni;
    final d = Math.sqrt(dr * dr + di * di);
    return {stiffness: d, transmission: Math.sqrt(nr * nr + ni * ni) / d};
  }

  /** Dynamic stiffness of the C position loop at `hz`, N m/rad. */
  public static function loopStiffness(inputs:HobberAccuracyInputs, velocityHz:Float,
      hz:Float):Float return loopTerms(inputs, velocityHz, hz).stiffness;

  /**
   * The C table's smoothness disturbances turned into position error: torque / dynamic stiffness at the harmonic's frequency (cogging, torque ripple at 1x, 2x, 3x
   * revolution, seal drag ripple at 2x, cutting force at the gash-pass frequency), and the encoder's interpolation error times the loop's transmission at the
   * signal-period frequency. Angle amplitudes, radians. `scalable` terms are the ones the vendor's smoothness numbers set (the RFQ spec).
   */
  public static function trackingTerms(inputs:HobberAccuracyInputs, velocityHz:Float):Array<TrackingTerm> {
    final out:Array<TrackingTerm> = [];
    final fC = cSpeedHz(inputs);
    final z = inputs.spec.teeth;
    function torque(id:String, kind:String, basis:String, amplitudeNm:Float, order:Float, note:String,
        improve:String, tooth:Bool = false):Void {
      final f = fC * order;
      final k = loopStiffness(inputs, velocityHz, f);
      out.push(TrackingTerm({
        id: id,
        kind: kind,
        basis: basis,
        amplitude: amplitudeNm,
        angle: amplitudeNm / k,
        order: order,
        frequencyHz: f,
        stiffness: k,
        note: note,
        improve: improve,
        toothPass: tooth
      }));
    }
    torque("C.trk.cogging", "cogging", tb(inputs, "coggingTorque"), tv(inputs, "coggingTorque"), 48,
      "cogging torque " + tv(inputs, "coggingTorque") + " N m peak, 48th harmonic",
      "Cogging compensation table; skewed or low-cogging motor; vendor value");
    final rip = inputs.cTorqueRipple * tv(inputs, "continuousTorque");
    for (h in 1...4) {
      torque("C.trk.ripple" + h, "ripple", "Assumed", rip / Math.pow(2, h - 1), h,
        "torque ripple " + inputs.cTorqueRipple * 100 / Math.pow(2, h - 1) + " % of continuous torque " + tv(inputs,
        "continuousTorque") + " N m (assumed), " + h + "x revolution",
        "Current-loop offset and gain calibration; vendor ripple figure");
    }
    torque("C.trk.seal", "seal", tb(inputs, "sealDragRipple"), tv(inputs, "sealDragRipple"), 2,
      "seal drag ripple " + tv(inputs, "sealDragRipple") + " N m peak, twice per revolution",
      "Low-drag or non-contact seal");
    torque("C.trk.cut", "cut", "Assumed", inputs.cCutRippleShare * inputs.tableTorqueNm, inputs.hobGashes * z,
      "cutting torque variation " + inputs.cCutRippleShare * 100 + " % (assumed) of the " + inputs.tableTorqueNm
      + " N m reaction at the gash-pass frequency (" + inputs.hobGashes + " gashes)",
      "Hob with more gashes; none needed", true);
    final order = 4096;
    final f = fC * order;
    final tr = loopTerms(inputs, velocityHz, f).transmission;
    final amp = tv(inputs, "interpolationError");
    final t = TrackingTerm({
      id: "C.trk.interpolation",
      kind: "interpolation",
      basis: tb(inputs, "interpolationError"),
      amplitude: amp / ARC,
      angle: amp * tr,
      order: order,
      frequencyHz: f,
      stiffness: 0,
      note: "encoder interpolation " + r2(amp / ARC) + "\" at the 4096th harmonic ("
        + r2(f) + " Hz) x loop transmission " + '${tr.roundTo(4)}' + " there",
      improve: "Encoder with a stated, low interpolation error; two read heads",
      toothPass: false
    });
    out.push(t);
    return out;
  }

  /**
   * The C smoothness specification for the RFQ: for each velocity-loop bandwidth, the largest cogging torque, torque ripple (fraction of continuous torque at 1x revolution,
   * 2x and 3x at the same ratios), seal ripple and encoder interpolation error that each keep Fp at `limit` alone, and the common scale of the assumed values that does
   * so together, every other row unchanged (RSS).
   */
  public static function smoothnessSpec(inputs:HobberAccuracyInputs, rows:Array<AccuracyContributor>, limit:Float,
      bandwidths:Array<Float>):Array<String> {
    final lines = [];
    final r2x = 2 * inputs.spec.pitchRadius() * 1000;
    var others = 0.0;
    for (c in rows) {
      if (!c.id.startsWith("C.trk.")) others += c.impact[1] * c.impact[1];
    }
    final room = limit * limit - others;
    lines.push("C table smoothness spec (Fp class " + TARGET_CLASS + " limit " + r2(limit)
      + " um; every row outside the C smoothness terms uses " + r2(Math.sqrt(others)) + " um RSS, room "
      + (room > 0 ? '${r2(Math.sqrt(room))}' : "none") + " um):");
    for (fv in bandwidths) {
      final terms = trackingTerms(inputs, fv);
      var total = 0.0;
      final kinds:Map<String, Float> = Map();
      final amps:Map<String, Float> = Map();
      for (t in terms) {
        if (!t.toothPass) {
          final fp = r2x * t.angle;
          total += fp * fp;
          final k0 = got(kinds, t.kind);
          kinds.set(t.kind, k0 + fp * fp);
          final a0 = got(amps, t.kind);
          amps.set(t.kind, a0 + t.amplitude);
        }
      }
      function alone(kind:String, unit:Float, name:String):String {
        final sumSq = got(kinds, kind);
        final own:Float = Math.sqrt(sumSq);
        final rest = total - own * own;
        final left = room - rest;
        if (left <= 0) return name + " none";
        final first = got(amps, kind);
        return name + " <= " + '${(first * Math.sqrt(left) / own / unit).roundTo(3)}';
      }
      final k = room > 0 ? Math.sqrt(room / total) : 0.0;
      lines.push("  velocity loop " + fv + " Hz (position " + r2(fv / inputs.cPositionRatio)
        + " Hz): Fp from the assumed smoothness set " + r2(Math.sqrt(total)) + " um; each alone: "
        + alone("cogging", 1, "cogging N m")
        + ", " + alone("ripple", tv(inputs, "continuousTorque") / 100 * 1.75,
        "ripple % of continuous torque at 1x rev") + ", " + alone("seal", 1,
        "seal ripple N m") + ", " + alone("interpolation", 1, "interpolation arcsec")
        + "; all together scaled x" + r2(k) + " (cogging " + r3(k * tv(inputs, "coggingTorque"))
        + " N m, ripple " + r3(k * inputs.cTorqueRipple * 100) + " %, seal " + r3(k * tv(inputs,
        "sealDragRipple")) + " N m, interpolation " + r2(k * tv(inputs, "interpolationError") / ARC) + "\")");
    }
    return lines;
  }

  static function got(m:Map<String, Float>, k:String):Float {
    final v = m.get(k);
    return v ?? 0.0;
  }

  /** The earlier view for comparison: the once-per-turn speed ripple integrated to angle, and what the position loop leaves of it. */
  public static function speedRippleCrossCheck(inputs:HobberAccuracyInputs):Array<String> {
    final rho = tv(inputs, "speedRipple");
    final r = inputs.spec.pitchRadius();
    final fC = cSpeedHz(inputs);
    final kp = 2 * Math.PI * inputs.cLoopVelocityHz / inputs.cPositionRatio;
    final open = 2 * r * rho * 1000;
    final w = 2 * Math.PI * fC;
    final sp = w / Math.sqrt(w * w + kp * kp);
    final equivalentTorque = rho * w * cInertia(inputs) * w;
    return [
      "Cross-check (the earlier view): a " + rho * 100 + " % once-per-turn speed ripple at " + r2(fC * 60)
        + " rpm integrated to angle is " + r2(open) + " um of Fp (2 r x " + rho
        + " rad), the open-loop (velocity mode) figure.",
      "  In position mode with the B encoder as reference the position loop corrects it: sensitivity |s / (s + Kp)| = "
        + '${sp.roundTo(4)}' + " at " + r3(fC) + " Hz (Kp " + r2(kp) + " 1/s), leaving "
        + r2(open * sp)
        + " um; a vendor's speed ripple is measured in velocity mode, so it overstates what a position-controlled table does. The same torque, seen as a disturbance, is "
        + '${equivalentTorque.roundTo(6)}'
        + " N m (J w^2 x ripple) at that frequency, far below the cogging and ripple torques that now decide."
    ];
  }

  static function pad(s:String, n:Int):String {
    return s.padEnd(n);
  }

  static function f(v:Float):String return v == 0 ? "-" : '${v.roundTo(2)}';

  public static function classText(c:Null<Int>):String return c == null ? ">11" : '$c';

  /** The printed report of one result: a table per group, totals, class, ranking. */
  public static function report(inputs:HobberAccuracyInputs, result:AccuracyResult, rows:Bool = true):Array<String> {
    final lines:Array<String> = [];
    final spec = inputs.spec;
    lines.push('Accuracy budget (tilt table ${result.compensated ? "loaded" : "NOT loaded"}), reference gear m ${spec.module} z ${spec.teeth} alpha ${r2(inputs.pressureAngle * 180 / Math.PI)} deg b ${spec.faceWidth} mm, d ${r2(spec.pitchDiameter())} mm');
    lines.push("Each row: bound on the parameter from that source alone, micrometres (size: tooth thickness, not an ISO parameter). Basis: Catalog (maker data), Model (read from the machine), Stated (quoted in the docs), Derived, Assumed.");
    lines.push(pad("source", 26) + pad("value", 22) + pad("basis", 9) + pad("fp", 8) + pad("Fp", 8) + pad("Fr",
      8) + pad("Falpha", 8) + pad("Fbeta", 8) + "size");
    var group = "";
    for (c in rows ? result.contributors : []) {
      if (c.group != group) {
        group = c.group;
        lines.push("-- " + group);
      }
      lines.push(pad(c.id, 26) + pad(f(c.value) + " " + c.unit, 22) + pad(c.basis, 9) + pad(f(c.impact[0]),
        8) + pad(f(c.impact[1]), 8) + pad(f(c.impact[2]), 8) + pad(f(c.impact[3]), 8) + pad(f(c.impact[4]),
        8) + f(c.size));
      lines.push("      basis: " + c.note);
      if (c.sensitivity != "") lines.push("      sensitivity: " + c.sensitivity);
    }
    lines.push(pad("RSS",
      57) + [for (p in 0...PARAMETERS.length) pad(f(result.rss[p]), 8)].join("") + f(result.sizeRss));
    lines.push(pad("worst case (sum)",
      57) + [for (p in 0...PARAMETERS.length) pad(f(result.worst[p]), 8)].join("") + f(result.sizeWorst));
    lines.push(pad("class " + TARGET_CLASS + " limit (ISO 1328-1 formula)",
      57) + [for (p in 0...PARAMETERS.length) pad(f(result.limitTarget[p]), 8)].join(""));
    lines.push(pad("class " + (TARGET_CLASS - 1) + " limit",
      57) + [for (p in 0...PARAMETERS.length) pad(f(result.limitFiner[p]), 8)].join(""));
    lines.push(pad("predicted class, RSS (equivalent)",
      57) + [for (p in 0...PARAMETERS.length) pad(classText(result.classRss[p]) + " ("
      + result.equivalentRss[p].roundTo(1) + ")", 8)].join(""));
    lines.push(pad("predicted class, worst case",
      57) + [for (p in 0...PARAMETERS.length) pad(classText(result.classWorst[p]) + " ("
      + result.equivalentWorst[p].roundTo(1) + ")", 8)].join(""));
    var overall = 0;
    var unknown = false;
    for (c in result.classRss) {
      if (c == null) unknown = true;
      else overall = Math.max(overall, c).toInt();
    }
    lines.push('predicted ISO 1328 class (RSS, worst parameter): ${unknown ? "worse than 11" : ("" + overall)}; target class $TARGET_CLASS');
    return lines;
  }

  /** The top `count` limiting rows with their improvements. */
  public static function limiting(result:AccuracyResult, count:Int = 3):Array<String> {
    final lines = [];
    final rows = ranked(result);
    for (i in 0...Math.min(count, rows.length).toInt()) {
      final c = rows[i];
      final s = share(c, result.limitTarget);
      lines.push((i + 1) + ". " + c.id + " (" + c.basis + "): " + f(c.impact[PARAMETERS.indexOf(s.parameter)])
        + " um on " + s.parameter + " = " + Math.round(s.fraction * 100) + " % of the class "
        + TARGET_CLASS + " limit (" + c.note + "). Improve: " + c.improve);
    }
    var big:Null<AccuracyContributor> = null;
    for (c in result.contributors) {
      if (big == null || c.size > big.size) big = c;
    }
    if (big != null && big.size > 0) {
      lines.push("Not class-graded: tooth thickness (size) RSS " + f(result.sizeRss) + " um, largest " + big.id
        + " " + f(big.size) + " um; static, set by the first-article trim. Improve: " + big.improve);
    }
    return lines;
  }
}
