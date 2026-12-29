package materia.machine.mechanisms;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.mechanisms.MechanismHelpers.Vec3;
import std.expression.Value;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Speed;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the differential-drive mobile robot chassis blueprint. */
struct MobileChassisParams {
  @:Range(min: 400mm, max: 1800mm) @:Doc(text: "Chassis overall length")
  public final lengthMm:Length = 700mm;
  @:Range(min: 320mm, max: 1400mm) @:Doc(text: "Chassis overall width")
  public final widthMm:Length = 520mm;
  @:Range(min: 80mm, max: 320mm) @:Doc(text: "Drive wheel outer diameter")
  public final wheelDiameterMm:Length = 160mm;
  @:Range(min: 100.0, max: 5000.0) @:Doc(text: "Onboard battery pack capacity (Wh)")
  public final batteryWh:Float = 600.0;
  @:Range(min: 5kg, max: 500kg) @:Doc(text: "Rated top-deck payload")
  public final payloadKg:Mass = 40kg;
}

/**
 * Pure-data ADR-006 autonomous mobile chassis blueprint (`machinekit:mobile-chassis`).
 *
 * Emits a clean non-overlapping deck chassis (`top_deck_plate`, `battery_bay`, `front_chassis`,
 * `rear_chassis`), differential left/right drive wheels + axles, and front/rear casters with stems,
 * exact outer-surface ports (`floor_contact`, `top_deck`, `front_bumper`, `rear_panel`,
 * `charge_port`), `MotorDriveFacet`, `BoltedFaceFacet` on `top_deck`, and BOM items.
 */
class MobileChassisBlueprint {
  public static inline final ID = "machinekit:mobile-chassis";
  public static inline final LABEL = "Mobile Robot Chassis";
  public static inline final DEFAULT_VERSION = "1";

  static inline final GRAVITY_MPS2:Float = 9.80665;
  static final BUS_VOLTAGE:Voltage = Voltage.volts(48.0);
  static final NOMINAL_SPEED:Speed = Speed.mps(1.5);
  static final DECK_THICKNESS:Length = Length.mm(16.0);

  /** Estimated chassis curb mass (excluding payload) from footprint and battery capacity. */
  public static function curbMass(length:Length, width:Length, batteryWh:Float):Mass {
    final footprintKg = length.toM() * width.toM() * 48.0;
    final batteryKg = batteryWh / 130.0;
    return Mass.kg(MechanismHelpers.round3(12.0 + footprintKg + batteryKg));
  }

  /** Total combined traction torque across the drive axle for grade + rolling + acceleration load. */
  public static function tractionTorque(grossMass:Mass, wheelDiameter:Length):Torque {
    // 0.03 rolling resistance + 0.05 (5% grade) + 0.06 (~0.6 m/s^2 acceleration) = 0.14 g equivalent
    final tractiveForce = Force.n(grossMass.toKg() * GRAVITY_MPS2 * 0.14);
    return Torque.fromLever(tractiveForce, wheelDiameter * 0.5);
  }

  /** Drive wheel angular velocity at `NOMINAL_SPEED`. */
  public static function nominalWheelSpeed(wheelDiameter:Length):AngularVelocity {
    final radiusM = (wheelDiameter * 0.5).toM();
    return AngularVelocity.radPerSec(NOMINAL_SPEED.toMps() / radiusM);
  }

  /** Continuous combined traction drive power `tractionTorque * nominalWheelSpeed`. */
  public static function tractionPower(grossMass:Mass, wheelDiameter:Length):Power {
    return tractionTorque(grossMass, wheelDiameter) * nominalWheelSpeed(wheelDiameter);
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<MobileChassisParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid MobileChassisParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final lengthMm = MechanismHelpers.readNumber(inputs, "lengthMm", 700.0);
    final widthMm = MechanismHelpers.readNumber(inputs, "widthMm", 520.0);
    final wheelDiameterMm = MechanismHelpers.readNumber(inputs, "wheelDiameterMm", 160.0);
    final payloadKg = MechanismHelpers.readNumber(inputs, "payloadKg", 40.0);
    final batteryWh = MechanismHelpers.readNumber(inputs, "batteryWh", 600.0);

    final maxWheelD = MechanismHelpers.clamp(Math.min(lengthMm * 0.35, widthMm * 0.55), 80.0, 320.0);
    final controls:Map<String, FieldControl> = [
      "wheelDiameterMm" => FieldControl(ParameterHints([], 80.0, MechanismHelpers.round3(maxWheelD), false),
        true, true, Number(Math.min(160.0, MechanismHelpers.round3(maxWheelD)), Length.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (payloadKg > 150.0 && wheelDiameterMm < 150.0) {
      findings.push(ComponentDiagnostic("mobile-chassis.wheel.undersized", "wheelDiameterMm",
        'Wheel diameter ${wheelDiameterMm} mm is small for ${payloadKg} kg payload; consider >= 150 mm', Warning));
    }
    if (batteryWh < 300.0 && payloadKg > 100.0) {
      findings.push(ComponentDiagnostic("mobile-chassis.battery.low-runtime", "batteryWh",
        'Battery capacity ${batteryWh} Wh yields short runtime under ${payloadKg} kg payload', Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<MobileChassisParams>(inputs)
      .mapErr(e -> 'Invalid mobile chassis parameters: $e');

    final lengthMmVal = MechanismHelpers.round3(params.lengthMm.toMm());
    final widthMmVal = MechanismHelpers.round3(params.widthMm.toMm());
    final wheelD = MechanismHelpers.round3(params.wheelDiameterMm.toMm());
    final payloadKgVal = MechanismHelpers.round3(params.payloadKg.toKg());
    final wheelR = wheelD * 0.5;
    final wheelWidth = MechanismHelpers.clamp(wheelD * 0.25, 28.0, 65.0);
    final wheelGap = 12.0;
    final hullY = Math.max(widthMmVal - 2.0 * (wheelWidth + wheelGap), 120.0);

    final casterD = MechanismHelpers.clamp(wheelD * 0.45, 36.0, 96.0);
    final casterR = casterD * 0.5;
    final casterW = MechanismHelpers.clamp(casterD * 0.4, 16.0, 36.0);
    final deckBottomZ = Math.min(casterD + 12.0, wheelD * 0.65);
    final hullZ = wheelD - deckBottomZ;
    final deckT = DECK_THICKNESS.toMm();
    final topDeckZ = wheelD + deckT;

    final bodyLen = lengthMmVal - 32.0;
    final batteryLen = MechanismHelpers.clamp(bodyLen * 0.36, 110.0, bodyLen * 0.5);
    final endBayLen = (bodyLen - batteryLen) * 0.5;
    final endBayOffsetX = (batteryLen + endBayLen) * 0.5;
    final wheelInnerY = hullY * 0.5 + wheelGap;
    final axleD = MechanismHelpers.clamp(wheelD * 0.16, 16.0, 34.0);
    final casterOffsetX = Math.max(lengthMmVal * 0.5 - casterR - 26.0, batteryLen * 0.5 + casterR + 8.0);
    final casterStemD = MechanismHelpers.clamp(casterW * 0.65, 14.0, 28.0);

    final features:Array<BlueprintFeature> = [
      // Three non-overlapping hull sections along X, touching cleanly at +-batteryLen/2
      MechanismHelpers.boxFeature("battery_bay", batteryLen, hullY, hullZ, 0.0, 0.0, deckBottomZ),
      MechanismHelpers.boxFeature("front_chassis", endBayLen, hullY, hullZ, endBayOffsetX, 0.0, deckBottomZ),
      MechanismHelpers.boxFeature("rear_chassis", endBayLen, hullY, hullZ, -endBayOffsetX, 0.0, deckBottomZ),
      // Full-footprint top mounting deck strictly above wheels and hull sections
      MechanismHelpers.boxFeature("top_deck_plate", lengthMmVal, widthMmVal, deckT, 0.0, 0.0, wheelD),
      // Left and right drive wheels + connecting axle stubs
      MechanismHelpers.cylinderFeature("axle_left", axleD, wheelGap, Vec3(0.0, hullY * 0.5, wheelR),
        Vec3(0.0, 1.0, 0.0)),
      MechanismHelpers.cylinderFeature("axle_right", axleD, wheelGap, Vec3(0.0, -hullY * 0.5, wheelR),
        Vec3(0.0, -1.0, 0.0)),
      MechanismHelpers.cylinderFeature("drive_wheel_left", wheelD, wheelWidth, Vec3(0.0, wheelInnerY, wheelR),
        Vec3(0.0, 1.0, 0.0)),
      MechanismHelpers.cylinderFeature("drive_wheel_right", wheelD, wheelWidth, Vec3(0.0, -wheelInnerY, wheelR),
        Vec3(0.0, -1.0, 0.0)),
      // Front and rear caster wheels + vertical stems strictly beneath chassis bays
      MechanismHelpers.cylinderFeature("caster_front", casterD, casterW, Vec3(casterOffsetX, 0.0, casterR),
        Vec3(0.0, 1.0, 0.0), -casterW * 0.5),
      MechanismHelpers.cylinderFeature("caster_stem_front", casterStemD, deckBottomZ - casterD,
        Vec3(casterOffsetX, 0.0, casterD), Vec3(0.0, 0.0, 1.0)),
      MechanismHelpers.cylinderFeature("caster_rear", casterD, casterW, Vec3(-casterOffsetX, 0.0, casterR),
        Vec3(0.0, 1.0, 0.0), -casterW * 0.5),
      MechanismHelpers.cylinderFeature("caster_stem_rear", casterStemD, deckBottomZ - casterD,
        Vec3(-casterOffsetX, 0.0, casterD), Vec3(0.0, 0.0, 1.0))
    ];

    final lenQty = params.lengthMm;
    final widQty = params.widthMm;
    final wheelQty = params.wheelDiameterMm;
    final mass = curbMass(lenQty, widQty, params.batteryWh);
    final grossMass = mass + params.payloadKg;
    final ratedTorque = tractionTorque(grossMass, wheelQty);
    final peakTorque = ratedTorque * 2.5;
    final ratedSpeed = nominalWheelSpeed(wheelQty);
    final maxSpeed = ratedSpeed * 1.4;
    final power = tractionPower(grossMass, wheelQty);
    final current:Current = power / BUS_VOLTAGE;

    final topDeckPose = BlueprintPose.translate(0.0, 0.0, MechanismHelpers.round3(topDeckZ));
    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("floor_contact", "machinekit.floor", BlueprintPose.identity(), [
        "lengthMm" => Number(lengthMmVal, Length.DIMENSION),
        "widthMm" => Number(widthMmVal, Length.DIMENSION)
      ]),
      BlueprintPort.datum("top_deck", "machinekit.mount", topDeckPose, [
        "lengthMm" => Number(lengthMmVal, Length.DIMENSION),
        "widthMm" => Number(widthMmVal, Length.DIMENSION),
        "payloadKg" => Number(payloadKgVal, Mass.DIMENSION)
      ]),
      BlueprintPort.datum("front_bumper", "machinekit.bumper",
        MechanismHelpers.poseFacingPosX(lengthMmVal * 0.5, 0.0, wheelD + deckT * 0.5)),
      BlueprintPort.datum("rear_panel", "machinekit.panel",
        MechanismHelpers.poseFacingNegX(-lengthMmVal * 0.5, 0.0, wheelD + deckT * 0.5)),
      BlueprintPort.datum("charge_port", "electrical.charge",
        MechanismHelpers.poseFacingNegX(-bodyLen * 0.5, 0.0, deckBottomZ + hullZ * 0.5), [
          "voltage" => Number(BUS_VOLTAGE.toVolts(), Voltage.DIMENSION),
          "batteryWh" => Number(params.batteryWh, "")
        ])
    ];

    final boltSpanX = Length.mm(Math.max(lengthMmVal - 100.0, 160.0));
    final boltSpanY = Length.mm(Math.max(widthMmVal - 100.0, 140.0));
    final topDeckBoltedFace = BoltedFaceFacet.tapped("top_deck", topDeckPose,
      BoltedFaceFacet.rectangularHoles(boltSpanX, boltSpanY), "M6", Length.mm(12.0), DECK_THICKNESS, {
        material: Aluminium,
        rated: true,
        portName: "top_deck"
      });
    final motorFacet = MotorDriveFacet('amr-diff-${Math.round(wheelD)}mm', power, ratedTorque, peakTorque,
      ratedSpeed, maxSpeed, true, "IP54", BUS_VOLTAGE, current, "floor_contact", "top_deck");

    final sku = 'MK-AMR-${Math.round(lengthMmVal)}X${Math.round(widthMmVal)}-${Math.round(params.batteryWh)}WH';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem(sku, 'Differential Mobile Robot Chassis Frame & Deck', 1),
      MechanismHelpers.bomItem('MK-WHL-DRV-${Math.round(wheelD)}',
        'Hub-Motor Traction Wheel (${Math.round(wheelD)}mm OD)', 2),
      MechanismHelpers.bomItem('MK-CST-${Math.round(casterD)}', 'Swivel Caster Assembly (${Math.round(casterD)}mm OD)',
        2),
      MechanismHelpers.bomItem('MK-BAT-48V-${Math.round(params.batteryWh)}WH',
        '48V LiFePO4 Battery Pack (${Math.round(params.batteryWh)}Wh)', 1)
    ];

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      topDeckBoltedFace.toFacet(),
      BlueprintFacet("machinekit.mobile-spec", [
        "lengthMm" => Number(lengthMmVal, Length.DIMENSION),
        "widthMm" => Number(widthMmVal, Length.DIMENSION),
        "wheelDiameterMm" => Number(wheelD, Length.DIMENSION),
        "deckHeightMm" => Number(MechanismHelpers.round3(topDeckZ), Length.DIMENSION),
        "batteryWh" => Number(params.batteryWh, ""),
        "payloadKg" => Number(payloadKgVal, Mass.DIMENSION),
        "curbMassKg" => Number(mass.toKg(), Mass.DIMENSION)
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "tires" => Text("polyurethane-90a")
      ])
    ].concat(MechanismHelpers.purchasingAndBomFacets(sku,
      'Autonomous Mobile Chassis (${Math.round(lengthMmVal)}x${Math.round(widthMmVal)}mm, ${Math.round(payloadKgVal)}kg)',
      "make-assembly", "MachineKit Mobility", mass, bomItems));

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
