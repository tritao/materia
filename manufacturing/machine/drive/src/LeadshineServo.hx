package materia.machine.motion;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.catalog.Catalog;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import std.collections.ReadonlyMap;
import std.thread.Once;

/** 50–7500 W ELM1/ELM2, 220/380 VAC. Face at z=0, housing -Z, separate rotating shaft +Z.
 * Interfaces follow datasheet pp. 3–16; extrusion, rear cover and connector shapes are approximations.
 * E = brake, F = no brake. ELM1 uses magnetic feedback, ELM2 optical; both are 23 bit.
 */
class LeadshineServo extends ServoMotor {
  public static inline final SOURCE =
    "https://www.leadshine.com/upfiles/downloads/006a40c553d0c6fc60a1221d6a764222_1675822261873.pdf";
  public static inline final MS1AE_SOURCE = "https://www.leadshine.com/product-detail/ELM2L-1500LA100FT-H%20MS1AE.html";
  /**
    Winding data from Leadshine's product pages (Technical Data), for the motors whose pages state it: torque constant
    N m/A, back-EMF V/krpm, line resistance Ω (±10 %) and inductance mH (±20 %). The pages do not say whether the back
    EMF is RMS or peak; it is read as line-to-line RMS, as `ServoElectricalRating` states it.
   **/
  static final WINDINGS:ReadonlyMap<String, {
    final kt:Float,
    final keVPerKrpm:Float,
    final lineOhms:Float,
    final lineMh:Float,
    final page:String
  }> = [
    "ELM2H-0850LD130E-HD" => {
      kt: 0.84,
      keVPerKrpm: 64,
      lineOhms: 1.1,
      lineMh: 5.2,
      page: "https://www.leadshine.com/product-detail/ELM2H-0850LD130E-HD.html"
    },
    "ELM2H-0850LD130F-HD" => {
      kt: 0.84,
      keVPerKrpm: 64,
      lineOhms: 1.1,
      lineMh: 5.2,
      page: "https://www.leadshine.com/product-detail/ELM2H-0850LD130F-HD.html"
    },
    "ELM2H-1300LD130F-HD" => {
      kt: 0.88,
      keVPerKrpm: 62.5,
      lineOhms: 0.56,
      lineMh: 3.4,
      page: "https://www.leadshine.com/product-detail/ELM2H-1300LD130F-HD.html"
    }
  ];
  /** Bearing and seal losses outside the copper loss: not published, assumed as for the generic servos. */
  public static inline final ASSUMED_MECHANICAL_EFFICIENCY:Float = 0.95;
  static final table = Once<Catalog<LeadshineServoSpec>>();
  /** Whether the winding constants are an assumed high-voltage estimate, so a driver and a supply can be wired to it. */
  public final assumedWinding:Bool;
  var massDeclared:Bool = false;

  public static function catalog():Catalog<LeadshineServoSpec> {
    return table.get(() -> {
      final rows:Array<LeadshineServoSpec> = [];
      final powers = [50, 100, 200, 400, 750, 1000];
      final lengths = [56.7, 67.7, 71.6, 88.8, 90.9, 103.9];
      final brakedLengths = [84.0, 95, 100.9, 118.1, 121.9, 134.9];
      final torques = [0.16, 0.32, 0.64, 1.27, 2.39, 3.18];
      final peaks = [0.48, 0.95, 1.92, 3.81, 7.17, 9.54];
      final currents = [0.93, 0.92, 1.5, 2.1, 4.1, 5.7];
      final peakCurrents = [2.88, 2.85, 4.5, 6.5, 13.4, 17.7];
      final inertias = [0.036, 0.062, 0.28, 0.56, 1.5, 2.0];
      final brakedInertias = [0.046, 0.072, 0.30, 0.58, 1.65, 2.15];
      final masses = [0.28, 0.38, 1.0, 1.3, 2.12, 2.8];
      final brakedMasses = [0.44, 0.54, 1.3, 1.55, 2.7, 3.4];
      for (series in ["ELM1", "ELM2"]) {
        for (i in 0...powers.length) {
          for (brake in [false, true]) {
            final frame = if (i < 2) 40 else if (i < 4) 60 else 80;
            final winding = series == "ELM1" ? "MA" : "LA";
            rows.push({
              designation: '${series}H-${("" + powers[i]).padStart(4, "0")}${winding}${frame}${brake ? "E" : "F"}',
              series: series,
              brake: brake,
              watts: powers[i],
              voltage: 220,
              ratedRpm: 3000,
              maxRpm: 5000,
              face: frame,
              bodyLength: brake ? brakedLengths[i] : lengths[i],
              shaftDiameter: if (frame == 40) 8 else if (frame == 60) 14 else 19,
              shaftLength: if (frame == 40) 25 else if (frame == 60) 30 else 35,
              boltCircle: if (frame == 40) 46 else if (frame == 60) 70 else 90,
              holeDiameter: if (frame == 40) 4.5 else if (frame == 60) 5.5 else 6.5,
              flangeThickness: if (frame == 40) 5 else if (frame == 60) 6.6 else 8.1,
              pilotDiameter: if (frame == 40) 30 else if (frame == 60) 50 else 70,
              pilotHeight: 3,
              connectorHeight: if (frame == 40) 35 else if (frame == 60) 45 else 55,
              keyLength: if (frame == 40) 14 else if (frame == 60) 22.5 else 25,
              keyWidth: if (frame == 40) 3 else if (frame == 60) 5 else 6,
              keyHeight: if (frame == 40) 3 else if (frame == 60) 5 else 6,
              keyFloor: if (frame == 40) 6.2 else if (frame == 60) 11 else 15.5,
              ratedTorque: torques[i],
              peakTorque: peaks[i],
              ratedCurrent: currents[i],
              peakCurrent: peakCurrents[i],
              rotorInertia: (brake ? brakedInertias[i] : inertias[i]) * 1e-4,
              // ELM2 50 W brake mass is truncated in the PDF; ELM1's identical frame is used explicitly.
              mass: brake ? brakedMasses[i] : masses[i]
            });
          }
        }
      }
      for (row in LeadshineServoLargeCatalog.rows()) rows.push(row);
      // Exact page variant; keep the older PDF row and saved designation intact.
      final base = rows.filter(r -> r.designation == "ELM2L-1500LA100FT-H")[0];
      final pageVariant:LeadshineServoSpec = {
        designation: "ELM2L-1500LA100FT-H MS1AE",
        series: base.series,
        brake: base.brake,
        watts: base.watts,
        voltage: 400,
        ratedRpm: base.ratedRpm,
        maxRpm: base.maxRpm,
        face: base.face,
        bodyLength: base.bodyLength,
        shaftDiameter: base.shaftDiameter,
        shaftLength: base.shaftLength,
        boltCircle: base.boltCircle,
        holeDiameter: base.holeDiameter,
        flangeThickness: base.flangeThickness,
        pilotDiameter: base.pilotDiameter,
        pilotHeight: base.pilotHeight,
        connectorHeight: base.connectorHeight,
        keyLength: base.keyLength,
        keyWidth: base.keyWidth,
        keyHeight: base.keyHeight,
        keyFloor: base.keyFloor,
        ratedTorque: base.ratedTorque,
        peakTorque: base.peakTorque,
        ratedCurrent: 4.5,
        peakCurrent: 13.5,
        rotorInertia: base.rotorInertia,
        mass: base.mass
      };
      rows.push(pageVariant);
      return Catalog("Leadshine servo",
        s -> s.designation,
        rows,
        s -> ({
          source: s.designation == pageVariant.designation ? MS1AE_SOURCE : SOURCE,
          sources: s.designation == pageVariant.designation ? [SOURCE, MS1AE_SOURCE] : [SOURCE],
          standard: null,
          standardEdition: null,
          dimensionKind: Mixed,
          conformance: NominalEnvelope,
          verifiedFields: [
            "face",
            "bodyLength",
            "shaftDiameter",
            "shaftLength",
            "boltCircle",
            "holeDiameter",
            "flangeThickness",
            "pilotDiameter",
            "pilotHeight",
            "connectorHeight",
            "keyLength",
            "keyWidth",
            "keyFloor",
            "keyHeight",
            "voltage",
            "ratedRpm",
            "maxRpm",
            "ratedTorque",
            "peakTorque",
            "ratedCurrent",
            "peakCurrent",
            "rotorInertia"
          ]
        }));
    });
  }

  public static function model(designation:String):LeadshineServo return LeadshineServo(catalog().get(designation));

  /**
   * The servo with an assumed winding (the generic high-voltage estimate from its rated torque and speed) so a driver can be wired
   * to it in a simulation. Leadshine publishes no winding constants and the ELM2H is a 220 V class motor: the voltage class
   * against the machine's supply is an open electrical decision, labelled assumed on its actuator.
   */
  public static function driven(designation:String):LeadshineServo return LeadshineServo(catalog().get(designation),
    true);

  private function new(public final spec:LeadshineServoSpec, assumedWinding:Bool = false) {
    final rpm = 2 * Math.PI / 60;
    super({
      designation: spec.designation,
      ratedTorque: spec.ratedTorque,
      peakTorque: spec.peakTorque,
      ratedSpeed: spec.ratedRpm * rpm,
      maxSpeed: spec.maxRpm * rpm,
      rotorInertia: spec.rotorInertia,
      encoderCounts: 8388608,
      bodyDiameter: spec.face,
      bodyLength: spec.bodyLength,
      shaftDiameter: spec.shaftDiameter,
      shaftLength: spec.shaftLength,
      electrical: spec.voltage > 220 || assumedWinding ? ServoMotor.highVoltageWinding(spec.ratedTorque,
        spec.ratedRpm * rpm) : ServoMotor.acWinding(spec.ratedTorque,
        spec.ratedRpm * rpm)
    },
      Catalog);
    this.assumedWinding = assumedWinding;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", spec.designation == "ELM2L-1500LA100FT-H MS1AE" ? MS1AE_SOURCE : SOURCE)));
    var i = 1;
    for (p in boltPattern()) addConnector('bolt${i++}', Mount, AssemblyFrames.axial(p.x, p.y, 0));
    addConnector("pilot", Mount, AssemblyFrames.axial(0, 0, spec.pilotHeight));
  }

  /** Split published total mass between housing and exposed shaft, avoiding double counting.
   * Total centre is estimated at the body midpoint; housing inertia is unknown.
   */
  override public function massProperties(detail:ComponentDetail = Preview):materia.machine.component.MassProperties {
    if (!massDeclared) {
      final rotating = shaft().massProperties();
      final housingMass = spec.mass - rotating.mass;
      declareMass(housingMass,
        Vector(
        -rotating.mass * rotating.centreOfMass.x / housingMass,
        -rotating.mass * rotating.centreOfMass.y / housingMass,
        (-spec.mass * spec.bodyLength / 2 - rotating.mass * rotating.centreOfMass.z) / housingMass));
      massDeclared = true;
    }
    return super.massProperties(detail);
  }

  /** The winding from the motor's product page (`WINDINGS`), or the assumed winding when requested; none where
   * Leadshine does not state one and no assumption was requested, so estimates are never taken for vendor data.
   * Phase resistance is half the line value (star). */
  override public function electricalRating():Null<ServoElectricalRating> {
    final w = WINDINGS.get(spec.designation);
    if (w != null) {
      return {
        torqueConstant: w.kt,
        backEmfConstant: w.keVPerKrpm / (1000 * 2 * Math.PI / 60),
        phaseResistance: w.lineOhms / 2,
        mechanicalEfficiency: ASSUMED_MECHANICAL_EFFICIENCY
      };
    }
    return assumedWinding ? rating.electrical : null;
  }

  /** The product page the winding comes from, if Leadshine states one. */
  public function windingSource():Null<String> {
    final w = WINDINGS.get(spec.designation);
    return w?.page;
  }
  override public function ratedPhaseCurrent():Float return spec.ratedCurrent;
  public function torqueCurveEvidence():Array<LeadshineTorqueCurves.LeadshineTorqueCurve> return LeadshineTorqueCurves.evidenceFor(spec.designation);
  /** Explicit study-only ordinate; null for unmatched variants and speeds outside the graph. */
  public function studyContinuousTorque(rpm:Float):Null<Float> {
    final curve = LeadshineTorqueCurves.studyCurve(spec.designation);
    return curve == null ? null : LeadshineTorqueCurves.studyTorque(curve, rpm);
  }
  override public function actuator(id:String,
      joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator {
    final result = super.actuator(id, joint, volts, margin, current);
    final assumed = assumedWinding ? ["servo torque-speed interpolation",
      "servo winding constants"] : ["servo torque-speed interpolation"];
    final assumptions = assumedWinding ? [
      {quantity: "motor curve", label: "servo torque-speed interpolation"},
      {quantity: "winding", label: "servo winding constants"}
    ] : [{
      quantity: "motor curve",
      label: "servo torque-speed interpolation"
    }];
    if (spec.brake) {
      assumed.push("brake holding torque and delays");
      assumptions.push({quantity: "holding effort", label: "brake holding torque and delays"});
    }
    return {
      id: result.id,
      joint: result.joint,
      maxEffort: result.maxEffort,
      maxRate: result.maxRate,
      rotorInertia: result.rotorInertia,
      fullStepsPerRevolution: result.fullStepsPerRevolution,
      drive: result.drive,
      torqueSpeed: result.torqueSpeed,
      holdingTorque: result.holdingTorque,
      ratedTorque: result.ratedTorque,
      peakTorque: result.peakTorque,
      ratedSpeed: result.ratedSpeed,
      maxSpeed: result.maxSpeed,
      encoderCounts: result.encoderCounts,
      servoStiffness: result.servoStiffness,
      servoDamping: result.servoDamping,
      encoder: result.encoder,
      gearRatio: result.gearRatio,
      gearEfficiency: result.gearEfficiency,
      assumed: assumed,
      microsteps: result.microsteps,
      maxStepRate: result.maxStepRate,
      assumptions: assumptions,
      positionLoopRate: result.positionLoopRate,
      processVelocity: result.processVelocity,
      brake: result.brake,
      cylinder: result.cylinder,
      gearStiffness: result.gearStiffness,
      servoEncoderPlacement: result.servoEncoderPlacement,
      servoBandwidthHz: result.servoBandwidthHz,
      servoDampingRatio: result.servoDampingRatio
    };
  }

  /** The built-in holding brake of an `E` row (null on an `F` row). Its rating is assumed: see `LeadshineBrake`. */
  override public function motorBrakeSpec():Null<MotorBrakeSpec> return spec.brake
    ? LeadshineBrake(spec.ratedTorque) : null;

  override public function mounting():Null<materia.machine.motion.MotorFlange> return {
    face: spec.face,
    flangeThickness: spec.flangeThickness,
    pilotDiameter: spec.pilotDiameter,
    pilotHeight: spec.pilotHeight,
    holeDiameter: spec.holeDiameter,
    holes: boltPattern()
  };

  /** LA is the pitch-circle diameter, not the spacing of adjacent holes. */
  public function boltPattern():Array<{x:Float, y:Float}> {
    final h = spec.boltCircle / (2 * Math.sqrt(2));
    return [{x: h, y: h}, {x: -h, y: h}, {x: -h, y: -h}, {x: h, y: -h}];
  }

  /** Shaft stays separate so assembly joints can rotate it independently of the housing. */
  override public function shaft():SteppedShaft {
    final depth = spec.shaftDiameter - spec.keyFloor;
    final key = materia.machine.standard.ParallelKey.custom({
      minShaft: spec.shaftDiameter,
      maxShaft: spec.shaftDiameter,
      width: spec.keyWidth,
      height: spec.keyHeight,
      shaftDepth: depth,
      hubDepth: spec.keyHeight - depth
    },
      spec.keyLength);
    return SteppedShaft([{diameter: spec.shaftDiameter, length: spec.shaftLength}],
      null,
      [{name: "key", z0: spec.shaftLength - 3 - spec.keyLength, key: key}]);
  }

  /**
   * The motor's clearance envelope as axis-aligned boxes in its own frame (mounting face z = 0, body toward -z, connectors on +y): the
   * body and the two connector envelopes of `geometry`, which reach the published maximum LH from the shaft axis. The connectors'
   * positions along the body are **assumed** (the drawing gives LH only), and so is the room for the plug and its cable bend, which is
   * not included. Each row is `{x0, x1, y0, y1, z0, z1, name}`.
   */
  public function clearanceBoxes():Array<{x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float, name:String}> {
    final f = spec.face, l = spec.bodyLength, t = spec.flangeThickness, reach = 2 * (spec.connectorHeight - f / 2);
    return [
      {x0: -f / 2, x1: f / 2, y0: -f / 2, y1: f / 2, z0: -l, z1: 0.0, name: "body"},
      {
        x0: -0.14 * f,
        x1: 0.14 * f,
        y0: f / 2 - reach / 2,
        y1: f / 2 + reach / 2,
        z0: -t - 0.30 * f,
        z1: -t - 0.08 * f,
        name: "powerConnector"
      },
      {
        x0: -0.12 * f,
        x1: 0.12 * f,
        y0: f / 2 - reach / 2,
        y1: f / 2 + reach / 2,
        z0: -l + 0.08 * f,
        z1: -l + 0.27 * f,
        name: "encoderConnector"
      }
    ];
  }

  /** Continuous local-Z sweep of the envelope, retaining the narrow pilot/shaft
   * and each connector's axial region rather than filling a single large box.
   */
  override public function axialEnvelope(minOffset:Float, maxOffset:Float, includeShaft:Bool = false):Part {
    if (!Math.isFinite(minOffset)
      || !Math.isFinite(maxOffset) || minOffset > maxOffset) {
      throw "Invalid servo axial sweep";
    }
    final f = spec.face;
    final l = spec.bodyLength;
    final t = spec.flangeThickness;
    final reach = 2 * (spec.connectorHeight - f / 2);
    return materia.machine.component.PartRecordings.evaluate(b -> {
      final origin = Vector(0, 0, 0), up = Vector.Z();
      final pieces:Array<materia.cad.parametric.Feature> = [
        b.boxBetween(-f / 2, f / 2, -f / 2, f / 2, -l + minOffset, maxOffset),
        b.cylinderAlong(origin, up, spec.pilotDiameter / 2, minOffset, spec.pilotHeight + maxOffset),
        b.boxBetween(-0.14 * f, 0.14 * f, f / 2 - reach / 2, f / 2 + reach / 2, -t - 0.30 * f + minOffset,
          -t - 0.08 * f + maxOffset),
        b.boxBetween(-0.12 * f, 0.12 * f, f / 2 - reach / 2, f / 2 + reach / 2, -l + 0.08 * f + minOffset,
          -l + 0.27 * f + maxOffset)
      ];
      if (includeShaft) {
        pieces.push(b.cylinderAlong(origin, up, spec.shaftDiameter / 2, minOffset,
          spec.shaftLength + maxOffset));
      }
      b.unionAll(pieces);
    });
  }

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final f = spec.face;
    final l = spec.bodyLength;
    final t = spec.flangeThickness;
    function block(w:Float, d:Float, z0:Float, z1:Float, x:Float = 0, y:Float = 0):materia.cad.parametric.Feature
      return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z0, z1);
    final axis = Vector(0, 0, 0);
    final up = Vector.Z();
    final parts:Array<materia.cad.parametric.Feature> = [];
    if (detail == Envelope) {
      parts.push(b.label(block(f, f, -l, 0), "Envelope"));
    }
    else {
      final holes:Array<materia.cad.parametric.Feature> = [for (p in boltPattern()) b.cylinderAlong(Vector(p.x, p.y, 0),
        up, spec.holeDiameter / 2, -t - 0.1, 0.1)];
      parts.push(b.label(b.cutAll(block(f, f, -t, 0), holes, [for (k in 0...holes.length) 'bolt ${k + 1}']), "Flange"));
      // Undimensioned cover proportions and longitudinal ribs are visual approximations.
      // Recessed extrusion corners leave the flange through-holes accessible.
      final rear = Math.min(0.22 * l, 0.3 * f);
      final half = f / 2 - 1;
      final c = 0.30 * f;
      final outline = [
        Vector(-half + c, -half),
        Vector(half - c, -half),
        Vector(half, -half + c),
        Vector(half, half - c),
        Vector(half - c, half),
        Vector(-half + c, half),
        Vector(-half, half - c),
        Vector(-half, -half + c)
      ];
      parts.push(b.label(b.extrude(b.polygon(outline,
        materia.cad.modeling.Plane(Vector(0, 0, -l + rear), Vector.X(), Vector.Z())), l - rear - t),
        "Housing"));
      parts.push(b.label(block(0.88 * f, 0.88 * f, -l, -l + rear), "Encoder cover"));
      for (side in [-1, 1]) {
        for (i in 0...5) {
          final offset = (i - 2) * f * 0.09;
          final at = (side < 0 ? "-" : "+") + '${i + 1}';
          parts.push(b.label(block(f * 0.035, f * 0.055, -l + rear, -t, side * (f / 2 - f * 0.0175), offset),
            'Rib X$at'));
          parts.push(b.label(block(f * 0.055, f * 0.035, -l + rear, -t, offset, side * (f / 2 - f * 0.0175)),
            'Rib Y$at'));
        }
      }
    }
    final pilot = b.cylinderAlong(axis, up, spec.pilotDiameter / 2, 0, spec.pilotHeight);
    parts.push(detail == Preview ? b.label(b.cutAll(pilot,
      [b.cylinderAlong(axis, up, spec.shaftDiameter / 2 + 0.05, -0.1, spec.pilotHeight + 0.1)],
      ["shaft bore"]), "Pilot") : b.label(pilot, "Pilot"));
    // Two connector envelopes remain within published maximum LH; their exact positions are estimated.
    parts.push(b.label(block(0.28 * f, 2 * (spec.connectorHeight - f / 2), -t - 0.30 * f, -t - 0.08 * f, 0, f / 2),
      "Power connector"));
    parts.push(b.label(block(0.24 * f, 2 * (spec.connectorHeight - f / 2), -l + 0.08 * f, -l + 0.27 * f, 0, f / 2),
      "Encoder connector"));
    return b.label(b.unionAll(parts), "Servo motor");
  }

  /** The holes of a plate ahead of z = 0, `thickness` thick. Hole diameters follow the motor drawing. */
  override public function mountingHoles(thickness:Float,
      pilotClearance:Float = 0.2):Array<materia.cad.parametric.HoleSpec> {
    if (!Math.isFinite(thickness) || thickness <= 0 || !Math.isFinite(pilotClearance)
      || pilotClearance < 0) {
      throw "Servo mounting cutout needs positive thickness and nonnegative pilot clearance";
    }
    return [materia.machine.component.MountingHoles.bore("pilot", spec.pilotDiameter + pilotClearance,
      thickness)].concat(materia.machine.component.MountingHoles.clearance(boltPattern(), spec.holeDiameter,
      thickness));
  }

  override public function toolSpecs():Array<materia.machine.component.ToolSpec> return [materia.machine
    .component.ToolSpec("mountingCutout",
    [ComponentRecipeSupport.toolDepth(10), ComponentRecipeSupport.length("pilotClearance", 0.2)])];
  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "mountingCutout") return mountingCutout(values.number("depth"), values.number("pilotClearance"));
    return super.buildTool(name, values);
  }
  /** A Leadshine motor saves as its row of the servo-motor recipe. */
  override public function componentType():Null<ComponentType> return ServoMotor.namedRecipeType();
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    spec.designation).setToken("winding", assumedWinding ? "assumed" : "catalogue").setToken("material",
    materialSpec());
}

/**
 * The spring-applied holding brake built into a Leadshine ELM `E` servo. The datasheet (pp. 3-16) lists the brake only as an option
 * and gives no holding torque or delays, so the figures are assumed: twice the motor's rated torque (it must hold the shaft of a
 * vertical axis with the power off, and a servo brake of this class is rated well above rated torque), 50 ms to release and 30 ms
 * to apply, the values the other assumed brakes in this library use. Replace them from the supplier's brake data.
 */
class LeadshineBrake implements MotorBrakeSpec {
  final ratedTorque:Float;
  public function new(ratedTorque:Float) this.ratedTorque = ratedTorque;
  public function holdingTorque():Float return 2 * ratedTorque;
  public function releaseDelaySeconds():Float return 0.05;
  public function applicationDelaySeconds():Float return 0.03;
}
