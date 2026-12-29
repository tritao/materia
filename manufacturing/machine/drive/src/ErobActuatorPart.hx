package materia.machine.motion;

import materia.cad.InertiaTensor;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MountingHoles;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingFace;
import materia.machine.component.PartRecordings;
import materia.machine.component.ToolSpec;
import materia.machine.motion.ErobActuatorData as D;
import materia.machine.motion.ErobActuatorData.ErobInput;
import materia.machine.motion.PrecisionErrors;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.SocketHeadCapScrew;
import materia.material.ValueBasis;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.motion.DcBusConsumer.DcBusRequirement;
import materia.machine.motion.PrecisionErrors.PrecisionError;
import std.thread.Once;

/**
 * One physical side of an eRob 110 actuator, which is one purchase: the fixed `housing` (stator, amplifier, front
 * seat) or the turning `output` (the harmonic output flange). `ErobActuator` puts the two together with their
 * revolute joint. Rated values come from the maker's drawing (`ErobActuatorData`) and are `Catalog`; what it does
 * not publish (bearing moment rating and stiffness, brake holding torque) is `Assumed` and only present once an
 * assumption is entered as an input.
 *
 * CAD frame: axis along +Z, output mounting face at z=0, facing +Z. The pilot disc (Ø85) stands 16 mm above the
 * housing's front face (z=-16, measured on the maker's STEP), which is where the housing's `seat` connector is. The Ø110 housing runs
 * back to z=-76.2 and the Ø85 rear boss to z=-80.2.
 * Connectors: `axis` and `seat` (housing, Ø110 front face), `fixedBolt1..16` (housing, M4 on Ø102), `face` and
 * `outputBolt1..12` (output, M4 on Ø77), all at their faces with +Y along +Z. Bolt 1 of each pattern is on +X; the
 * drawing does not dimension the pattern phase.
 *
 * Electrical: a `power` port (48 V DC bus, `DcBusConsumer`) and a `bus` port (EtherCAT or CANopen), both on the
 * housing. The output encoder is an absolute multi-turn-free encoder read at the output flange, so it sees the load.
 */
class ErobActuatorPart extends MachineComponent implements MotorDrive implements EncoderPart implements DcBusConsumer {
  public static inline final HOUSING = "housing";
  public static inline final OUTPUT = "output";
  /** Share of the actuator's mass that turns with the output flange. Not published; estimated. */
  public static inline final OUTPUT_MASS_FRACTION = 0.12;
  /** Housing front face and the output mounting face, z in the CAD frame. */
  public static inline final SEAT_Z:Float = -D.PILOT_HEIGHT;

  public final variant:String;
  public final ratio:Int;
  public final encoderBits:Int;
  public final brake:Bool;
  public final bus:String;
  final row:D.ErobRatioRow;
  final inputs:ComponentValues;

  public static function parameters():Array<ComponentParameter> return [
    P.choice("variant", [HOUSING, OUTPUT], HOUSING),
    P.choice("ratio", [for (r in D.ratios()) '${r.ratio}'], "100"),
    P.choice("encoderBits", ["19", "20"], "20"),
    P.flag("brake", true),
    P.choice("bus", ["EtherCAT", "CANopen"], "EtherCAT"),
    P.optionalScalar("momentRating"),
    P.optionalScalar("bearingStiffness"),
    P.optionalScalar("brakeHoldingTorque")
  ];

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    variant = v.token("variant");
    final parsedRatio = (switch Int.parse(v.token("ratio").trim()) {
      case Ok(parsed): parsed;
      case Err(_): null;
    });
    if (parsedRatio == null) throw 'Invalid eRob ratio "${v.token("ratio")}"';
    final parsedEncoderBits = (switch Int.parse(v.token("encoderBits").trim()) {
      case Ok(parsed): parsed;
      case Err(_): null;
    });
    if (parsedEncoderBits == null) throw 'Invalid eRob encoder bits "${v.token("encoderBits")}"';
    ratio = parsedRatio;
    encoderBits = parsedEncoderBits;
    brake = v.boolean("brake");
    bus = v.token("bus");
    row = D.row(ratio);
    final grade = D.encoderGrade(encoderBits);
    inputs = v.copy();
    final tag = 'EROB110I-V6D-${ratio}-E${encoderBits}${brake ? "B" : ""}-${bus == "EtherCAT" ? "EC" : "CO"}';
    super(variant == HOUSING ? tag : tag + "-OUTPUT",
      if (variant == HOUSING)
      'Integrated strain-wave actuator eRob 110 (V6 rev D), $ratio:1, $encoderBits-bit output encoder, $bus, 48 V'
      + (if (brake) ", brake" else "") else 'Output flange of eRob 110 actuator $ratio:1',
      variant == HOUSING ? "aluminium 6061" : "steel",
      false,
      v);
    addFacet(EngineeringMetadata(ComponentValues().setToken("ratingsBasis", "Catalog")
      .setToken("errorsBasis", "Catalog").setToken("source", D.SOURCE)));
    addFacet(PrecisionErrors([
      PrecisionError("outputRepeatability", grade.repeatability, "arcsec", Catalog),
      PrecisionError("outputAbsoluteAccuracy", grade.absolute, "arcsec", Catalog)
    ]));
    for (input in ["momentRating", "bearingStiffness", "brakeHoldingTorque"]) {
      final value = v.optionalNumber(input);
      if (value != null && !(value > 0)) throw 'eRob input $input must be positive';
    }
    if (brake == false
      && v.optionalNumber("brakeHoldingTorque") != null) {
      throw "eRob without brake has no holding torque";
    }
    final total = brake ? D.MASS_BRAKED : D.MASS;
    final rotating = total * OUTPUT_MASS_FRACTION;
    if (variant == HOUSING) {
      final mass = total - rotating;
      final r = D.BODY_DIAMETER / 2;
      final b = D.BORE_DIAMETER / 2;
      final length = D.BODY_LENGTH - D.REAR_SPIGOT_HEIGHT + SEAT_Z;
      final iz = mass * (r * r + b * b) / 2;
      final ix = mass * (3 * (r * r + b * b) + length * length) / 12;
      declareMass(mass, Vector(0, 0, SEAT_Z - length / 2), InertiaTensor(ix, 0, 0, ix, 0, iz));
      addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
      addConnector("seat", Mount, AssemblyFrames.axial(0, 0, SEAT_Z));
      for (i in 0...D.FIXED_BOLT_COUNT) {
        final point = fixedBolt(i);
        addConnector('fixedBolt${i + 1}', Mount, AssemblyFrames.axial(point.x, point.y, SEAT_Z));
      }
      addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: true});
      addPort({name: "bus", kind: Signal, role: Consumer, iface: Unspecified, required: true});
    } else {
      final r = D.OUTPUT_PILOT_DIAMETER / 2;
      final b = D.BORE_DIAMETER / 2;
      final h = D.PILOT_HEIGHT;
      final iz = rotating * (r * r + b * b) / 2;
      final ix = rotating * (3 * (r * r + b * b) + h * h) / 12;
      declareMass(rotating, Vector(0, 0, -h / 2), InertiaTensor(ix, 0, 0, ix, 0, iz));
      includedInPurchase(housingDesignation());
      addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
      addConnector("face", Face, AssemblyFrames.axial(0, 0, 0));
      for (i in 0...D.OUTPUT_BOLT_COUNT) {
        final point = outputBolt(i);
        addConnector('outputBolt${i + 1}', Mount, AssemblyFrames.axial(point.x, point.y, 0));
      }
    }
  }

  function housingDesignation():String {
    return 'EROB110I-V6D-${ratio}-E${encoderBits}${brake ? "B" : ""}-${bus == "EtherCAT" ? "EC" : "CO"}';
  }

  /** Bolt `index` (0-based) of the housing's front-face M4 pattern. */
  public static function fixedBolt(index:Int):{x:Float, y:Float} {
    final a = 2 * Math.PI * index / D.FIXED_BOLT_COUNT, r = D.FIXED_PITCH_CIRCLE / 2;
    return {x: r * Math.cos(a), y: r * Math.sin(a)};
  }

  /** Bolt `index` (0-based) of the output flange's M4 pattern. */
  public static function outputBolt(index:Int):{x:Float, y:Float} {
    final a = 2 * Math.PI * index / D.OUTPUT_BOLT_COUNT, r = D.OUTPUT_PITCH_CIRCLE / 2;
    return {x: r * Math.cos(a), y: r * Math.sin(a)};
  }

  // Ratings ------------------------------------------------------------------------------------------------

  public var ratioRow:D.ErobRatioRow {
    get return row;
  }
  /** Output speed at rated torque on the 48 V bus, rad/s. */
  public function ratedSpeed():Float return row.speedRpm * 2 * Math.PI / 60;
  /** Output rotor inertia seen at the output flange: the motor rotor through the ratio squared, kg m2. */
  public function reflectedInertia():Float return (brake ? D.ROTOR_INERTIA_BRAKED : D.ROTOR_INERTIA) * ratio * ratio;

  /** The assumed or unpublished inputs, each with its value when one was entered. */
  public function unpublishedInputs():Array<ErobInput> return [for (u in D.unpublished()) if (u.name
    != "brakeHoldingTorque" || brake) {
      name: u.name,
      value: inputs.optionalNumber(u.name),
      unit: u.unit,
      basis: Assumed,
      reason: inputs.optionalNumber(u.name) == null ? u.reason + " (no assumption entered)" : "Assumed: " + u.reason
    }];

  function assumedValue(name:String):Null<Float> return inputs.optionalNumber(name);
  /** Permissible output-bearing moment, N m; null until an assumption is entered. */
  public function momentRating():Null<Float> return assumedValue("momentRating");
  public function bearingStiffness():Null<Float> return assumedValue("bearingStiffness");
  public function brakeHoldingTorque():Null<Float> return brake ? assumedValue("brakeHoldingTorque") : null;

  override public function motorDrive():Null<MotorDrive> return variant == HOUSING ? this : null;

  /**
   * The winding as the output flange sees it, for the bus sizing in `DriveSystem`: torque constant and back-EMF constant of the motor
   * (drawing) through the ratio, phase resistance half the line resistance, and the gear's efficiency (`ErobActuatorData.GEAR_EFFICIENCY`,
   * assumed). The back-EMF is taken as the line-to-line RMS value of the stated V per 1000 rpm.
   */
  public function electricalRating():Null<ServoElectricalRating> return variant == HOUSING ? {
    torqueConstant: D.TORQUE_CONSTANT * ratio,
    backEmfConstant: D.BACK_EMF / 1000 * 60 / (2 * Math.PI) * ratio,
    phaseResistance: D.LINE_RESISTANCE / 2,
    mechanicalEfficiency: D.GEAR_EFFICIENCY
  } : null;

  var amplifier:Null<MotorDriver>;

  /** The amplifier built into the housing: a drive binding names the housing as its own driver (`MachineAssembly.addMotor`). */
  override public function motorDriver():Null<MotorDriver> {
    if (variant != HOUSING) return null;
    if (amplifier == null) {
      amplifier = MotorDriver(D.INTEGRATED_AMPLIFIER,
        materia.machine.control.power.PhaseRmsCurrent(D.MOTOR_MAX_CURRENT));
    }
    return amplifier;
  }

  /** The brake once its holding torque is entered as an assumption (`brakeHoldingTorque`); the drawing gives neither it nor the delays. */
  override public function motorBrakeSpec():Null<MotorBrakeSpec> {
    final torque = brakeHoldingTorque();
    return torque == null ? null : ErobBrake(torque);
  }

  public function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator {
    if (variant != HOUSING) throw "Only the eRob housing drives a joint";
    if (volts < D.BUS_VOLTS * (1 - D.BUS_TOLERANCE) - 1e-9
      || volts > D.BUS_VOLTS * (1 + D.BUS_TOLERANCE) + 1e-9) {
      throw 'eRob 110 runs on ${D.BUS_VOLTS} V +-10 %, not $volts V';
    }
    final speed = ratedSpeed();
    return {
      id: id,
      joint: joint,
      maxEffort: row.peakTorque,
      maxRate: speed,
      rotorInertia: reflectedInertia(),
      drive: "servo",
      ratedTorque: row.ratedTorque,
      peakTorque: row.peakTorque,
      ratedSpeed: speed,
      maxSpeed: speed,
      torqueSpeed: [0, row.peakTorque, speed, row.ratedTorque],
      holdingTorque: brakeHoldingTorque(),
      encoderCounts: Math.pow(2, encoderBits),
      assumed: ["torque-speed interpolation between peak torque at standstill and rated torque at the table speed"],
      assumptions: [{quantity: "motor curve", label: "torque-speed interpolation; the drawing gives rated points only"}]
    };
  }

  /** The output encoder: absolute, `2^bits` counts per output turn, so it sees the load and no backlash is hidden. */
  public function encoder(id:String, joint:String):AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: "absolute",
    counts: Math.pow(2, encoderBits)
  };

  public function busRequirement(port:String):DcBusRequirement {
    if (variant != HOUSING || port != "power") throw 'eRob has no DC bus port "$port"';
    return {
      nominalVolts: D.BUS_VOLTS,
      minimumVolts: D.BUS_VOLTS * (1 - D.BUS_TOLERANCE),
      maximumVolts: D.BUS_VOLTS * (1 + D.BUS_TOLERANCE),
      ratedPower: D.RATED_POWER,
      regenerates: true
    };
  }

  /** Raises when `supply` cannot feed this actuator: voltage outside its band, or less than its rated power. */
  public function checkSupply(supply:ElectricalSupplyRating):Void {
    final need = busRequirement("power");
    final volts = supply.voltage.volts();
    if (volts < need.minimumVolts - 1e-9 || volts > need.maximumVolts + 1e-9)
      throw 'eRob needs ${need.minimumVolts}-${need.maximumVolts} V DC, the supply gives $volts V';
    if (volts * supply.current.amps() + 1e-9 < need.ratedPower)
      throw 'eRob needs ${need.ratedPower} W DC, the supply gives ${volts * supply.current.amps()} W';
  }

  // Geometry -----------------------------------------------------------------------------------------------

  /**
   * The maker's bolt patterns as faces (see `BoltedFace`), from the drawing data: the housing's front face, 16 M4 tapped `FIXED_THREAD_DEPTH`
   * deep (the maker's rated depth, 1.75 diameters in the aluminium housing: `BoltedFace.rated`), and the output flange, 12 M4 tapped
   * `OUTPUT_THREAD_DEPTH` deep in steel. Frames: the face plane with +Z into the actuator (down the axis), x along the CAD x, so y runs against the CAD y.
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    if (variant == HOUSING) {
      return [materia.machine.component.BoltedFace.tapped("front",
        materia.machine.component.BoltedFace.frameOf({x: 0, y: 0, z: SEAT_Z}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
        [for (i in 0...D.FIXED_BOLT_COUNT) {
          final p = fixedBolt(i);
          {
            x: p.x, y: -p.y
          };
        }],
          "M4",
          D.FIXED_THREAD_DEPTH,
          D.BODY_LENGTH - D.REAR_SPIGOT_HEIGHT + SEAT_Z, {
            material: materia.machine.component.BoltedFace.ThreadMaterial.Aluminium,
            rated: true
          })];
    }
    return [materia.machine.component.BoltedFace.tapped("output",
      materia.machine.component.BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
      [for (i in 0...D.OUTPUT_BOLT_COUNT) {
        final p = outputBolt(i);
        {
          x: p.x, y: -p.y
        };
      }],
        "M4",
        D.OUTPUT_THREAD_DEPTH,
        D.PILOT_HEIGHT, {material: materia.machine.component.BoltedFace.ThreadMaterial.Steel})];
  }

  override public function hasGeometry():Bool return true;

  /**
   * Each side turned round the hollow axis: the housing with its rear spigot, or the output flange's pilot disc; the outside and
   * the bore are named. The drawing taps the M4 holes of the face that side is bolted by (`fasteningFaces`).
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final bore = D.BORE_DIAMETER / 2;
    final face = variant == HOUSING ? SEAT_Z : 0.0;
    final section = variant == HOUSING ? materia.cad.parametric.recording.Outline(bore,
      -D.BODY_LENGTH).line(D.REAR_SPIGOT_DIAMETER / 2, -D.BODY_LENGTH)
      .line(D.REAR_SPIGOT_DIAMETER / 2, D.REAR_SPIGOT_HEIGHT - D.BODY_LENGTH).line(D.BODY_DIAMETER / 2,
      D.REAR_SPIGOT_HEIGHT - D.BODY_LENGTH)
      .to("outside", D.BODY_DIAMETER / 2, SEAT_Z).line(bore,
      SEAT_Z).close("bore") : materia.cad.parametric.recording.Outline(bore, SEAT_Z)
      .line(D.OUTPUT_PILOT_DIAMETER / 2, SEAT_Z).to("outside", D.OUTPUT_PILOT_DIAMETER / 2, 0).line(bore,
      0).close("bore");
    final body = b.label(section.turned(b), variant == HOUSING ? "Housing" : "Output flange");
    if (detail == Envelope) return body;
    // The face frame: on the face, +Z into the actuator (down the axis), so its y runs against the CAD y.
    final at = AssemblyFrames.fromRotationMatrix(0, 0, face, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final holes = variant == HOUSING ? MountingHoles.tapped([for (i in 0...D.FIXED_BOLT_COUNT) {
      final p = fixedBolt(i);
      {
        x: p.x, y: -p.y
      };
    }], "M4",
      D.FIXED_THREAD_DEPTH, false, "fixedBolt") : MountingHoles.tapped([for (i in 0...D.OUTPUT_BOLT_COUNT) {
      final p = outputBolt(i);
      {
        x: p.x, y: -p.y
      };
    }],
      "M4", D.OUTPUT_THREAD_DEPTH, false, "outputBolt");
    return b.label(b.holes(body, MountingHoles.placed(holes, at)), "Tapped holes");
  }

  override public function massGeometry():Null<Part> return null;

  /*
   * Tool for the part that receives this side, in this component's frame. Housing: the plate that holds it, which
   * wraps the housing's front `pocketDepth` (at least 8), passes the output pilot through a bore and carries
   * clearance holes for the 16 M4 screws; its top is `runningGap` below the output face so the turning flange clears
   * it. Output: the part bolted to the flange, ahead of z=0: 12 M4 clearance holes (Ø4.6 as drawn), and a bore for the
   * hollow axis that is the pilot's size plus `pilotClearance`.
   */
  /**
   * The cylinders a host is cut with to take this actuator, in its frame (along its axis): the housing's pocket, output bore and 16
   * screw clearances, or the output flange's 12 clearances and bore. Each is named; `mountingCutout` and `recordMountingCutout`
   * both build from this one list.
   */
  public function cutoutCylinders(pocketDepth:Float = 8, runningGap:Float = 1, pilotClearance:Float = 0.4,
      depth:Float = 0,
      ?outputClearance:Float):Array<{
        name:String,
        radius:Float,
        z0:Float,
        z1:Float,
        x:Float,
        y:Float
      }> {
    if (!(pocketDepth >= D.POCKET_DEPTH_MIN) || !(runningGap >= 0)
      || !(pilotClearance >= 0)) {
      throw "eRob mounting cutout needs a pocket of at least 8 mm and non-negative gaps";
    }
    final out = [];
    if (variant == HOUSING) {
      final floor = SEAT_Z, bottom = floor - pocketDepth, top = -runningGap;
      final screw = SocketHeadCapScrew.metric("M4", 10);
      out.push({
        name: "pocket",
        radius: (D.BODY_DIAMETER + 2 * D.BODY_DIAMETER_TOLERANCE + pilotClearance) / 2,
        z0: bottom - 0.1,
        z1: floor,
        x: 0.0,
        y: 0.0
      });
      out.push({
        name: "outputBore",
        radius: (D.OUTPUT_PILOT_DIAMETER + (outputClearance ?? pilotClearance + 1)) / 2,
        z0: floor - 0.1,
        z1: top + 0.1,
        x: 0.0,
        y: 0.0
      });
      for (i in 0...D.FIXED_BOLT_COUNT) {
        final p = fixedBolt(i);
        out.push({
          name: 'fixedBolt${i + 1}',
          radius: screw.clearanceDiameter(Medium) / 2,
          z0: floor - 0.1,
          z1: top + 0.1,
          x: p.x,
          y: p.y
        });
      }
    } else {
      final thickness = depth > 0 ? depth : 10;
      for (i in 0...D.OUTPUT_BOLT_COUNT) {
        final p = outputBolt(i);
        out.push({
          name: 'outputBolt${i + 1}',
          radius: D.OUTPUT_CLEARANCE_HOLE / 2,
          z0: -0.1,
          z1: thickness + 0.1,
          x: p.x,
          y: p.y
        });
      }
      out.push({
        name: "bore",
        radius: (D.BORE_DIAMETER + pilotClearance) / 2,
        z0: -0.1,
        z1: thickness + 0.1,
        x: 0.0,
        y: 0.0
      });
    }
    return out;
  }

  public function mountingCutout(pocketDepth:Float = 8, runningGap:Float = 1, pilotClearance:Float = 0.4,
      depth:Float = 0, ?outputClearance:Float):Part
    return PartRecordings.evaluate(b -> b.unionAll(recordMountingCutout(b, AssemblyFrames.identity(), pocketDepth,
      runningGap, pilotClearance, depth, outputClearance)));

  /** The same cylinders recorded in a host's recording, the actuator at `pose` in the host's frame; labelled by name. */
  public function recordMountingCutout(b:materia.cad.parametric.recording.DocumentBuilder, pose:AssemblyFrame,
      pocketDepth:Float = 8, runningGap:Float = 1,
      pilotClearance:Float = 0.4, depth:Float = 0, ?outputClearance:Float):Array<materia.cad.parametric.Feature> {
    final axis = AssemblyFrames.transformVector(pose, 0, 0, 1);
    return [for (c in cutoutCylinders(pocketDepth, runningGap, pilotClearance, depth, outputClearance)) {
      final o = AssemblyFrames.transformPoint(pose, c.x, c.y, 0);
      b.label(b.cylinderAlong(Vector(o.x, o.y, o.z),
        Vector(axis.x, axis.y, axis.z), c.radius, c.z0, c.z1), c.name);
    }];
  }

  /** Gap (diameter) between the output pilot and its bore in the plate that holds the housing, `ErobActuatorPart.mountingFace` and `ErobMount`. */
  public static inline final PILOT_BORE_CLEARANCE = 4.4;

  /**
   * The flange as the host must be cut for it. Housing: the front face (z = `SEAT_Z`, +Z into the host), with the output pilot's bore and
   * the 16 clearance holes for the M4 screws into the front face; the pocket behind it is not a probe. Output: the output face (z = 0), the
   * 12 clearance holes and the bore for the 12 M4 screws into the flange.
   */
  override public function mountingFace():Null<MountingFace> {
    if (variant == HOUSING) {
      return MountingFace(D.BODY_DIAMETER, D.BODY_DIAMETER, depth -> {
        final screw = SocketHeadCapScrew.metric("M4", 10);
        [MountingHoles.bore("outputBore", D.OUTPUT_PILOT_DIAMETER + PILOT_BORE_CLEARANCE,
          depth)].concat(MountingHoles.clearance([for (i in 0...D.FIXED_BOLT_COUNT)
          fixedBolt(i)], screw.clearanceDiameter(Medium), depth, "fixedBolt"));
      }, AssemblyFrames.translation(0, 0, SEAT_Z));
    }
    return MountingFace(D.OUTPUT_PITCH_CIRCLE, D.OUTPUT_PITCH_CIRCLE,
      depth -> MountingHoles.clearance([for (i in 0...D.OUTPUT_BOLT_COUNT) outputBolt(i)],
      D.OUTPUT_CLEARANCE_HOLE, depth, "outputBolt").concat([MountingHoles.bore("bore", D.BORE_DIAMETER + 0.4, depth)]));
  }

  override public function toolSpecs():Array<ToolSpec> return [ToolSpec("mountingCutout", variant == HOUSING ? [
    P.length("pocketDepth", D.POCKET_DEPTH_MIN),
    P.length("runningGap", 1),
    P.length("pilotClearance", 0.4)
  ] : [
    P.toolDepth(10),
    P.length("pilotClearance", 0.4)
  ])];

  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "mountingCutout") {
      return variant == HOUSING ? mountingCutout(values.number("pocketDepth"),
        values.number("runningGap"),
        values.number("pilotClearance")) : mountingCutout(D.POCKET_DEPTH_MIN, 1, values.number("pilotClearance"),
        values.number("depth"));
    }
    return super.buildTool(name, values);
  }

  // Recipe -------------------------------------------------------------------------------------------------

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.erob-actuator-part", parameters(),
      v -> ErobActuatorPart(v), true)
      .procured(_ -> Buy("ZeroErr", null, null)).requiring(v -> {
        final parsedRatio = (switch Int.parse(v.token("ratio").trim()) {
          case Ok(parsed): parsed;
          case Err(_): null;
        });
        if (parsedRatio == null) throw 'Invalid eRob ratio "${v.token("ratio")}"';
        final row = D.row(parsedRatio);
        final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
        final choice = materia.machine.component.Procurement.ProcurementCodec.choice;
        return [
          req("ratio", "1", null, null, row.ratio),
          req("peakTorque", "N m", row.peakTorque),
          req("ratedTorque", "N m", row.ratedTorque),
          req("busVoltage", "V", null, null, D.BUS_VOLTS),
          choice("encoderBits", v.token("encoderBits")),
          choice("brake", v.boolean("brake") ? "true" : "false"),
          choice("bus", v.token("bus"))
        ];
      }));
  }

  override public function componentType():Null<ComponentType> return recipeType();
}

/** The brake of an eRob: spring-applied on the motor shaft; torque from the entered assumption, delays assumed (`ErobActuatorData`). */
class ErobBrake implements MotorBrakeSpec {
  final torque:Float;
  public function new(torque:Float) this.torque = torque;
  public function holdingTorque():Float return torque;
  public function releaseDelaySeconds():Float return D.BRAKE_RELEASE_DELAY;
  public function applicationDelaySeconds():Float return D.BRAKE_APPLY_DELAY;
}
