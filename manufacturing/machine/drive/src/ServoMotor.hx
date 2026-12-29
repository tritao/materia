package materia.machine.motion;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.collections.ReadonlyArray;
import std.thread.Once;

/** What a servo motor can deliver, in SI units: torques in N m, speeds in rad/s, inertia in kg m². */
typedef ServoRating = {
  final designation:String;
  final ratedTorque:Float;
  final peakTorque:Float;
  final ratedSpeed:Float;
  final maxSpeed:Float;
  final rotorInertia:Float;
  /** Encoder counts per revolution. */
  final encoderCounts:Float;
  /** Round body, mm. */
  final bodyDiameter:Float;
  final bodyLength:Float;
  /** Exposed steel shaft dimensions, mm, measured from the mounting face. */
  final shaftDiameter:Float;
  final shaftLength:Float;
  final electrical:ServoElectricalRating;
}

/**
 * A servo motor: rated and peak torque, rated and maximum speed, rotor inertia and the encoder counts
 * of its own feedback. Its actuator is a servo drive, so a planner relies on its peak torque and
 * maximum speed and its rated torque bounds the average (see `PlanCheck`). Usually it drives a joint
 * through a `Gearbox`.
 *
 * The named ratings are generic: round numbers in the range of the 3000 rpm AC servo families made at 50,
 * 100, 200, 400, 750 and 1000 W (rated torque is power over 3000 rpm, peak three times that, 5000 rpm at most, a little
 * under 20 bits' worth of encoder). They are assumptions, not a vendor's datasheet.
 * CAD frame: mounting face at z=0, body toward -Z, shaft along +Z. Connectors: `mountFace`, `shaftAxis`.
 */
class ServoMotor extends MachineComponent implements MotorDrive implements EncoderPart {
  /** Assumed DC bus for the low-voltage servo winding family. */
  public static final LOW_VOLTAGE_BUS:materia.machine.control.power.DcVoltage =
    materia.machine.control.power.DcVoltage(48);
  /** Assumed 48 V winding: back EMF uses at most eighty percent of the bus
   * at maximum speed, capped at 0.06 V/(rad/s) line RMS. Rated copper loss
   * is five percent of mechanical output. Resistance scales with the motor. */
  public static function lowVoltageWinding(ratedTorque:Float, ratedSpeed:Float, maxSpeed:Float):ServoElectricalRating {
    final backEmf = Math.min(0.06, 0.8 * LOW_VOLTAGE_BUS.volts() / (Math.sqrt(2.0) * maxSpeed));
    final constant = backEmf * Math.sqrt(3.0);
    final current = ratedTorque / constant;
    return {
      torqueConstant: constant,
      backEmfConstant: backEmf,
      phaseResistance: 0.05 * ratedTorque * ratedSpeed / (3 * current * current),
      mechanicalEfficiency: 0.95
    };
  }
  /** Reference 200 V class AC winding, with the same assumed rated loss budget. */
  public static function acWinding(ratedTorque:Float, ratedSpeed:Float):ServoElectricalRating {
    return winding(ratedTorque, ratedSpeed, 0.3);
  }
  /** Assumed 400 V class winding, selected independently of the installed supply. */
  public static function highVoltageWinding(ratedTorque:Float, ratedSpeed:Float):ServoElectricalRating {
    return winding(ratedTorque, ratedSpeed, 0.6);
  }
  static function winding(ratedTorque:Float, ratedSpeed:Float, backEmf:Float):ServoElectricalRating {
    final constant = backEmf * Math.sqrt(3.0);
    final current = ratedTorque / constant;
    return {
      torqueConstant: constant,
      backEmfConstant: backEmf,
      phaseResistance: 0.05 * ratedTorque * ratedSpeed / (3 * current * current),
      mechanicalEfficiency: 0.95
    };
  }
  static final table = Once<ReadonlyArray<ServoRating>>();

  public static function ratings():ReadonlyArray<ServoRating> {
    return table.get(() -> {
      final rpm = 2.0 * Math.PI / 60.0;
      function generic(name:String,
          watts:Float,
          inertia:Float,
          face:Float,
          length:Float,
          shaftDiameter:Float,
          shaftLength:Float):ServoRating {
        final rated = watts / (3000.0 * rpm);
        return {
          designation: name,
          ratedTorque: rated,
          peakTorque: 3.0 * rated,
          ratedSpeed: 3000.0 * rpm,
          maxSpeed: 5000.0 * rpm,
          rotorInertia: inertia,
          encoderCounts: 131072,
          bodyDiameter: face,
          bodyLength: length,
          shaftDiameter: shaftDiameter,
          shaftLength: shaftLength,
          electrical: acWinding(rated, 3000.0 * rpm)
        };
      }
      final rows:Array<ServoRating> = [
        generic("GENERIC-SERVO-50W", 50, 3.0e-6, 40, 70, 8, 20),
        generic("GENERIC-SERVO-100W", 100, 5.0e-6, 40, 85, 8, 20),
        generic("GENERIC-SERVO-200W", 200, 2.5e-5, 60, 100, 14, 30),
        generic("GENERIC-SERVO-400W", 400, 5.0e-5, 60, 130, 14, 30),
        generic("GENERIC-SERVO-750W", 750, 1.2e-4, 80, 145, 19, 35),
        // 80-frame envelope and inertia of a Leadshine ELM2H-1000LA80F class motor.
        generic("GENERIC-SERVO-1000W", 1000, 2.0e-4, 80, 104, 19, 35)
      ];
      // Distinct saved designations preserve the selected winding on reconstruction.
      final baseRows = rows.copy();
      for (row in baseRows) {
        rows.push({
          designation: row.designation.replace("GENERIC-SERVO-", "GENERIC-LV-SERVO-"),
          ratedTorque: row.ratedTorque,
          peakTorque: row.peakTorque,
          ratedSpeed: row.ratedSpeed,
          maxSpeed: row.maxSpeed,
          rotorInertia: row.rotorInertia,
          encoderCounts: row.encoderCounts,
          bodyDiameter: row.bodyDiameter,
          bodyLength: row.bodyLength,
          shaftDiameter: row.shaftDiameter,
          shaftLength: row.shaftLength,
          electrical: lowVoltageWinding(row.ratedTorque, row.ratedSpeed, row.maxSpeed)
        });
      }
      for (row in baseRows) {
        rows.push({
          designation: row.designation.replace("GENERIC-SERVO-", "GENERIC-HV-SERVO-"),
          ratedTorque: row.ratedTorque,
          peakTorque: row.peakTorque,
          ratedSpeed: row.ratedSpeed,
          maxSpeed: row.maxSpeed,
          rotorInertia: row.rotorInertia,
          encoderCounts: row.encoderCounts,
          bodyDiameter: row.bodyDiameter,
          bodyLength: row.bodyLength,
          shaftDiameter: row.shaftDiameter,
          shaftLength: row.shaftLength,
          electrical: highVoltageWinding(row.ratedTorque, row.ratedSpeed)
        });
      }
      for (name in LeadshineServo.catalog().designations()) rows.push(LeadshineServo.model(name).rating);
      return rows;
    });
  }

  static final namedRecipe = Once<materia.machine.component.ComponentType>();
  public static function namedRecipeType():materia.machine.component.ComponentType {
    return namedRecipe.get(() -> materia.machine.component.ComponentType("machinekit.motion.servo-motor",
      [
        materia.machine.component.ComponentRecipeSupport.choice("designation",
          [for (row in ratings()) row.designation],
          "GENERIC-SERVO-200W"),
        // A Leadshine row wired to a driver in a simulation carries an assumed winding (LeadshineServo.driven).
        materia.machine.component.ComponentRecipeSupport.choice("winding", ["catalogue", "assumed"], "catalogue")
      ],
      v -> v.token("winding") == "assumed" && LeadshineServo.catalog().exists(v.token("designation"))
      ? LeadshineServo.driven(v.token("designation")) : model(v.token("designation")),
      true,
      {bomExcludedInputs: ["winding"]}).numbered(partNumberFor).procured(procurementFor).requiring(requirementsFor));
  }

  /** Selection data comes from the same rating row used by the motor. */
  public static function requirementsFor(v:materia.machine
    .component.ComponentValues):Array<materia.machine.component.Procurement.ProcurementRequirement> {
    for (row in ratings()) {
      if (row.designation == v.token("designation")) return requirementsForRating(row);
    }
    throw 'Unknown servo rating "${v.token("designation")}"';
  }

  public static function requirementsForRating(row:ServoRating):Array<materia.machine.component.Procurement.ProcurementRequirement> {
    final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
    return [
      req("ratedTorque", "N m", row.ratedTorque),
      req("peakTorque", "N m", row.peakTorque),
      req("ratedSpeed", "rad/s", row.ratedSpeed),
      req("maxSpeed", "rad/s", row.maxSpeed),
      req("encoderResolution", "count/rev", row.encoderCounts),
      req("shaftDiameter", "mm", null, null, row.shaftDiameter),
      req("shaftLength", "mm", row.shaftLength)
    ];
  }

  public static function procurementFor(v:materia.machine.component.ComponentValues):materia.machine
    .component.Procurement {
    final name = v.token("designation");
    return LeadshineServo.catalog().exists(name) ? Buy("Leadshine", name, null) : Buy(null, null, null);
  }

  /** The same assumed motor has one identity across its housing representations. */
  public static function partNumberFor(v:materia.machine.component.ComponentValues):String {
    final model = v.token("designation");
    return model.startsWith("GENERIC-") ? "SERVO-ASSUMED-" + model.removePrefix("GENERIC-") : model;
  }

  /** Named generic or Leadshine servo. Vendor rows retain their catalog provenance. */
  public static function model(designation:String, basis:materia.material.ValueBasis = Assumed):ServoMotor {
    if (LeadshineServo.catalog().exists(designation)) return LeadshineServo.model(designation);
    for (rating in ratings()) {
      if (rating.designation
        == designation) {
        return basis == Assumed ? CatalogServoMotor(rating) : ServoMotor(rating,
          basis);
      }
    }
    throw 'Unknown servo motor "$designation"; known: ${[for (rating in ratings()) rating.designation].join(", ")}';
  }

  public static function basisFromToken(token:String):materia.material.ValueBasis return switch token {
    case "derived":
      Derived;
    case "catalog":
      Catalog;
    case "stated":
      Stated;
    case "assumed":
      Assumed;
    case "measured":
      Measured;
    case _:
      throw 'Unknown servo ratings basis "$token"';
  };

  public function basisToken():String return switch ratingsBasis {
    case Derived:
      "derived";
    case Catalog:
      "catalog";
    case Stated:
      "stated";
    case Assumed:
      "assumed";
    case Measured:
      "measured";
  };

  public function new(public final rating:ServoRating, public final ratingsBasis:materia.material.ValueBasis = Stated) {
    if (!(rating.ratedTorque > 0) || !(rating.peakTorque >= rating.ratedTorque) || !(rating.ratedSpeed > 0)
      || !(rating.maxSpeed >= rating.ratedSpeed) || !(rating.rotorInertia >= 0) || !(rating.encoderCounts
      >= 0)) {
      throw "A servo needs 0 < rated torque <= peak torque, 0 < rated speed <= maximum speed and finite ratings";
    }
    for (dimension in [rating.bodyDiameter,
      rating.bodyLength, rating.shaftDiameter, rating.shaftLength]) {
      if (!(dimension > 0)
        || !Math.isFinite(dimension)) {
        throw "A servo needs finite positive body and shaft dimensions";
      }
    }
    final electrical = rating.electrical;
    for (value in [
      electrical.torqueConstant,
      electrical.backEmfConstant,
      electrical.phaseResistance,
      electrical.mechanicalEfficiency
    ]) {
      if (!(value > 0) || !Math.isFinite(value)) throw "A servo needs finite positive winding ratings";
    }
    if (electrical.mechanicalEfficiency > 1) throw "Motor efficiency exceeds one";
    super(rating.designation, 'Servo motor, ${Dimension.format(rating.peakTorque)} N m peak', "aluminium 6061", true);
    switch ratingsBasis {
      case Assumed | Stated | Derived:
        final basis = '$ratingsBasis';
        addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
          .setToken("ratingsBasis", basis).setToken("errorsBasis", basis).setToken("source", "")));
      default:
    }
    if (isExactly(ServoMotor)) {
      addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null),
        requirementsForRating(rating)));
    }
    addConnector("mountFace", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftAxis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftEnd", Axis, AssemblyFrames.axial(0, 0, rating.shaftLength));
  }

  override public function motorDrive():Null<MotorDrive> return this;
  public function electricalRating():Null<ServoElectricalRating> return rating.electrical;

  /** A servo reads its own shaft: the built-in encoder at the rating's counts, taken as incremental (needs homing)
   * unless a catalogue says otherwise. */
  public function encoder(id:String, joint:String):materia.assembly.AssemblyDefinition.AssemblyEncoder
    return {id: id, joint: joint, kind: "incremental", counts: rating.encoderCounts};
  public function ratedPhaseCurrent():Float return rating.ratedTorque / rating.electrical.torqueConstant;

  /** The actuator: a servo drive with its peak torque and maximum speed as the limits a planner may rely on. */
  public function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator return {
    id: id,
    joint: joint,
    maxEffort: rating.peakTorque,
    maxRate: rating.maxSpeed,
    rotorInertia: rating.rotorInertia,
    drive: "servo",
    ratedTorque: rating.ratedTorque,
    peakTorque: rating.peakTorque,
    ratedSpeed: rating.ratedSpeed,
    maxSpeed: rating.maxSpeed,
    encoderCounts: rating.encoderCounts,
    servoEncoderPlacement: "motor",
    torqueSpeed: [0, rating.peakTorque, rating.ratedSpeed, rating.peakTorque, rating.maxSpeed, rating.ratedTorque],
    assumed: ratingsBasis == Assumed ? ["servo ratings", "motor-side encoder placement"] : null,
    assumptions: ratingsBasis == Assumed ? [
      {quantity: "motor curve", label: "servo ratings"},
      {quantity: "inertia", label: "servo ratings"},
      {quantity: "speed limit", label: "servo ratings"},
      {
        quantity: "encoder placement",
        label: "motor-side feedback assumed from ServoMotor.rating.encoderCounts; no external output encoder authored"
      }
    ] : null
  };

  override public function carriesJournal():Bool return true;

  /** Supplier or explicitly assumed mounting dimensions; never infer them from body size. */
  public function mounting():Null<MotorFlange> return null;

  override public function axisMotor():Null<AxisMotor> {
    final face = mounting();
    if (face == null) return null;
    return AxisMotor(this,
      face,
      rating.shaftDiameter,
      rating.shaftLength,
      depth -> mountingHoles(depth),
      face.holeDiameter > 0 ? depth -> mountingTappedHoles(depth) : null);
  }

  /**
   * The pilot and the tap-drill holes of the flange's bolts: what a tapped host (a motor mount) is cut with. The host's bore is
   * the pilot's nominal diameter, so the tool is 0.1 mm smaller: it asks for the hole, not for a clearance on top of it.
   */
  public function mountingTappedHoles(depth:Float, pilotClearance:Float = -0.1):Array<materia.cad.parametric.HoleSpec> {
    final face = mounting();
    if (face == null || !Math.isFinite(depth)
      || depth <= 0) {
      throw "Servo needs declared mounting data and positive cutout depth";
    }
    final bolt = materia.machine.component.MountingFace.boltFor(face.holeDiameter);
    return [materia.machine.component.MountingHoles.bore("pilot", face.pilotDiameter + pilotClearance,
      depth)].concat(materia.machine.component.MountingHoles.tapped(face.holes, bolt.name, depth));
  }

  /** Pilot and fastener clearances from the declared interface, in the mounting face, for a plate `depth` thick. */
  public function mountingHoles(depth:Float, pilotClearance:Float = 0.2):Array<materia.cad.parametric.HoleSpec> {
    final face = mounting();
    if (face == null
      || !Math.isFinite(depth) || depth <= 0) {
      throw "Servo needs declared mounting data and positive cutout depth";
    }
    return [materia.machine.component.MountingHoles.bore("pilot", face.pilotDiameter + pilotClearance,
      depth)].concat(materia.machine.component.MountingHoles.clearance(face.holes, face.holeDiameter, depth));
  }

  /** The mounting holes' tools as one owned solid in the mounting face; the caller closes it. */
  public function mountingCutout(depth:Float,
      pilotClearance:Float = 0.2):Part return materia.machine.component.MountingHoles
    .tool(mountingHoles(depth, pilotClearance));

  /**
   * The flange face of a drilled flange: clearance holes in the flange, screws entering from the flange's back face into a
   * tapped host. A tapped flange (a stepper that takes the mount's screws) is a receiving face and is not described here.
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    final flange = mounting();
    if (flange == null || !(flange.holeDiameter > 0)) return [];
    // The flange lies behind its face (-Z); the face frame looks into the motor, so its y axis is -Y.
    return [materia.machine.component.BoltedFace.clamped("flange",
      materia.machine.component.BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
      [for (hole in flange.holes) {x: hole.x, y: -hole.y}],
      flange.holeDiameter,
      flange.flangeThickness, {size: flange.screw})];
  }

  /** Explicit, unverified flange rows for the generic motor families. */
  public static function assumedMounting(designation:String):MotorFlange {
    var face = 0.0;
    var pilot = 0.0;
    var pitch = 0.0;
    var hole = 0.0;
    if ((designation.endsWith("50W") && !designation.endsWith("750W"))
      || designation.endsWith("100W")) {
      face = 40;
      pilot = 30;
      pitch = 31;
      hole = 3.5;
    } else if (designation.endsWith("200W") || designation.endsWith("400W")) {
      face = 60;
      pilot = 50;
      pitch = 50;
      hole = 5.5;
    } else if (designation.endsWith("1000W")) {
      // Common 80-frame pattern: four holes on a 90 mm PCD (63.64 mm square pitch), as Leadshine ELM2H-1000.
      face = 80;
      pilot = 70;
      pitch = 90 / Math.sqrt(2);
      hole = 6.6;
    } else if (designation.endsWith("750W")) {
      face = 80;
      pilot = 70;
      pitch = 70;
      hole = 6.6;
    } else {
      throw "No assumed flange row for " + designation;
    }
    return {
      face: face,
      flangeThickness: 6,
      pilotDiameter: pilot,
      pilotHeight: 2,
      holeDiameter: hole,
      holes: [for (x in [
        -1,
        1
      ]) for (y in [
        -1,
        1
      ]) {
        x: x * pitch / 2, y: y * pitch / 2
      }]
    };
  }

  /** Continuous local-Z clearance sweep. The default bounds the actual envelope;
   * families may override this with a tighter union of swept features.
   */
  public function axialEnvelope(minOffset:Float, maxOffset:Float, includeShaft:Bool = false):Part {
    if (!Math.isFinite(minOffset)
      || !Math.isFinite(maxOffset) || minOffset > maxOffset) {
      throw "Invalid motor axial envelope";
    }
    final envelope = geometry(Envelope);
    final bounds = envelope.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    envelope.close();
    final top = includeShaft ? Math.max(high.get_z(), rating.shaftLength) : high.get_z();
    return materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(low.get_x(), high.get_x(), low.get_y(),
      high.get_y(),
      low.get_z() + minOffset, top + maxOffset));
  }

  /** The exposed rotating shaft is a separate part attached to the driven joint. */
  public function shaft():SteppedShaft return SteppedShaft([{
    diameter: rating.shaftDiameter,
    length: rating.shaftLength
  }]);

  override public function hasGeometry():Bool return true;

  /**
   * The envelope is the box behind the mounting face, square to the flange; the preview the motor body
   * (`MotorBody`), with bolt holes only where the mounting interface is declared. A family may record its own.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final face = rating.bodyDiameter;
    final length = rating.bodyLength;
    if (detail == Envelope) {
      return b.label(b.boxBetween(-face / 2, face / 2, -face / 2, face / 2, -length, 0),
        "Envelope");
    }
    final declared = mounting();
    return MotorBody.record(b,
      face,
      length,
      declared?.flangeThickness ?? Math.max(6, face * 0.1),
      declared?.holeDiameter ?? 0,
      declared?.holes ?? [],
      declared == null ? null : reliefDiameter(declared));
  }

  /** Room left round a flange screw head for its driver, mm (assumed: no maker's drawing gives the corner relief). */
  public static inline final RELIEF_MARGIN:Float = 1.0;

  /**
   * The diameter of the corner relief behind the flange round each bolt axis: the head of the screw the flange's hole takes
   * (`MotorFlange.screw`, else the largest catalogue screw whose medium clearance hole is no wider than the flange's) plus
   * `RELIEF_MARGIN`. The catalogue gives no relief dimension, so this is assumed from the screw.
   */
  public static function reliefDiameter(flange:MotorFlange):Null<Float> {
    final screw = flange.screw;
    final spec = screw == null ? materia.machine.standard.SocketHeadCapScrew.takenByHole(flange.holeDiameter)
      : materia.machine.standard.SocketHeadCapScrew.catalog().get(screw);
    return spec == null ? null : spec.headDiameter + RELIEF_MARGIN;
  }

  /** The motor's mass is that of its body as a solid cylinder of the flange's width (the drawn body does not set it). */
  override public function massGeometry():Null<Part> return materia.machine.component.PartRecordings.evaluate(massBody);

  /** The body the mass is computed from: a cylinder of the body diameter behind the mounting face. */
  public function massBody(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature
    return b.cylinderZ(rating.bodyDiameter / 2, -rating.bodyLength, 0);
}

/** A catalogue servo keeps its source designation in saved assemblies. Explicit rating objects
 * remain code-only, so reconstruction never silently replaces their stated or edited ratings.
 */
private class CatalogServoMotor extends ServoMotor {
  public function new(rating:ServoRating) super(rating, Assumed);
  override public function mounting():Null<MotorFlange> return ServoMotor.assumedMounting(rating.designation);
  override public function componentType():Null<materia.machine.component.ComponentType> return ServoMotor.namedRecipeType();
  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setToken("designation",
    rating.designation).setToken("material",
    materialSpec());
}
