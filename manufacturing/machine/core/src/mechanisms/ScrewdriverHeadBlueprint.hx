package materia.machine.mechanisms;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.facets.PneumaticFacet;
import materia.machine.mechanisms.MechanismHelpers.Vec3;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the automated robotic screwdriver head blueprint. */
struct ScrewdriverHeadParams {
  @:Range(min: 0.2Nm, max: 25Nm) @:Doc(text: "Maximum fastening torque")
  public final maxTorqueNm:Torque = 3.5Nm;
  @:Choice(values: "M3,M4,M5,M6") @:Doc(text: "Target metric screw size")
  public final screwSize:String = "M4";
  @:Doc(text: "Include vacuum screw-retention nosepiece")
  public final hasVacuumNose:Bool = true;
  @:Range(min: 15mm, max: 150mm) @:Doc(text: "Compliance feed slide stroke")
  public final strokeMm:Length = 40mm;
}

/** Catalog envelope for a metric screw size. */
struct ScrewSizeSpec {
  public final size:String;
  public final nominalDiameter:Length;
  public final headDiameter:Length;
  public final minTorque:Torque;
  public final defaultTorque:Torque;
  public final maxTorque:Torque;
  public final yieldWarningTorque:Torque;
}

/**
 * Pure-data ADR-006 automated screwdriver head blueprint (`machinekit:screwdriver-head`).
 *
 * Emits non-overlapping mount block, compliance slide guide, driver body, bit chuck, optional
 * vacuum nosepiece, and bit tip shank; exposes `mount`, `bit_tip`, `air_in`, `power_in`, and
 * `feeder_in` ports; and attaches `MotorDriveFacet`, `BoltedFaceFacet`, and `PneumaticFacet.suction`
 * when `hasVacuumNose == true`.
 */
class ScrewdriverHeadBlueprint {
  public static inline final ID = "machinekit:screwdriver-head";
  public static inline final LABEL = "Automated Screwdriver Head";
  public static inline final DEFAULT_VERSION = "1";

  static final BUS_VOLTAGE:Voltage = Voltage.volts(48.0);
  static final RATED_SPEED:AngularVelocity = AngularVelocity.rpm(800.0);
  static final MAX_SPEED:AngularVelocity = AngularVelocity.rpm(1200.0);

  static final SCREW_SPECS:ReadonlyArray<ScrewSizeSpec> = [
    ScrewSizeSpec("M3", Length.mm(3.0), Length.mm(5.5), Torque.nm(0.2), Torque.nm(1.1), Torque.nm(2.5),
      Torque.nm(1.8)),
    ScrewSizeSpec("M4", Length.mm(4.0), Length.mm(7.0), Torque.nm(0.8), Torque.nm(3.5), Torque.nm(5.5),
      Torque.nm(4.2)),
    ScrewSizeSpec("M5", Length.mm(5.0), Length.mm(8.5), Torque.nm(2.0), Torque.nm(6.0), Torque.nm(11.0),
      Torque.nm(8.5)),
    ScrewSizeSpec("M6", Length.mm(6.0), Length.mm(10.0), Torque.nm(4.0), Torque.nm(11.0), Torque.nm(25.0),
      Torque.nm(15.0))
  ];

  public static function screwSizes():Array<String> return [for (s in SCREW_SPECS) s.size];

  public static function screwSpec(size:String):Null<ScrewSizeSpec> {
    for (s in SCREW_SPECS) {
      if (s.size == size) return s;
    }
    return null;
  }

  /** Continuous spindle power at rated fastening speed `maxTorque * ratedSpeed`. */
  public static function ratedSpindlePower(maxTorque:Torque):Power return maxTorque * RATED_SPEED;

  /** Effective vacuum retention nozzle cross-sectional area from screw head diameter. */
  public static function vacuumNoseArea(spec:ScrewSizeSpec):Area {
    final radius = spec.headDiameter * 0.45;
    return (radius * radius) * Math.PI;
  }

  public static function estimatedMass(maxTorque:Torque, stroke:Length, hasVacuumNose:Bool):Mass {
    final kg = 1.15 + maxTorque.toNm() * 0.08 + stroke.toMm() * 0.008 + (hasVacuumNose ? 0.18 : 0.0);
    return Mass.kg(MechanismHelpers.round3(kg));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ScrewdriverHeadParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid ScrewdriverHeadParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final size = MechanismHelpers.readText(inputs, "screwSize", "M4");
    final maxTorqueNm = MechanismHelpers.readNumber(inputs, "maxTorqueNm", 3.5);
    final spec = screwSpec(size);

    if (spec == null) {
      return InterfaceState([
        "screwSize" => FieldControl(ParameterHints(screwSizes(), null, null, false), true, true, Text("M4"))
      ], [
        ComponentDiagnostic("screwdriver.screw-size.unknown", "screwSize", 'Unknown screw size "$size"', Error)
      ]);
    }

    final controls:Map<String, FieldControl> = [
      "screwSize" => FieldControl(ParameterHints(screwSizes(), null, null, false), true, true, Text("M4")),
      "maxTorqueNm" => FieldControl(ParameterHints([], spec.minTorque.toNm(), spec.maxTorque.toNm(), false),
        true, true, Number(spec.defaultTorque.toNm(), Torque.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (Torque.nm(maxTorqueNm) > spec.yieldWarningTorque) {
      findings.push(ComponentDiagnostic("screwdriver.torque.high-for-screw", "maxTorqueNm",
        'Torque ${maxTorqueNm} Nm exceeds typical ISO 8.8 yield threshold (${spec.yieldWarningTorque.toNm()} Nm) for $size',
        Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<ScrewdriverHeadParams>(inputs)
      .mapErr(e -> 'Invalid screwdriver parameters: $e');
    final spec = screwSpec(params.screwSize);
    if (spec == null) return Err('Unknown screw size "${params.screwSize}"');

    final ratedTorque = params.maxTorqueNm;
    final maxTorqueNmVal = MechanismHelpers.round3(ratedTorque.toNm());
    final strokeMmVal = MechanismHelpers.round3(params.strokeMm.toMm());

    final mountH = 16.0;
    final slideH = strokeMmVal + 52.0;
    final driverLen = 112.0;
    final driverD = MechanismHelpers.clamp(34.0 + maxTorqueNmVal * 1.4, 34.0, 58.0);
    final chuckLen = 28.0;
    final noseLen = strokeMmVal + 24.0;
    final noseD = params.hasVacuumNose ? Math.max(spec.headDiameter.toMm() + 9.0, 15.0)
      : Math.max(spec.headDiameter.toMm() + 4.0, 10.0);
    final bitLen = 16.0;
    final spindleY = 14.0;
    final slideY = -(driverD * 0.5 + 4.0);

    final chuckZ = mountH + driverLen;
    final noseZ = chuckZ + chuckLen;
    final bitStartZ = noseZ + noseLen;
    final bitTipZ = bitStartZ + bitLen;

    final features:Array<BlueprintFeature> = [
      MechanismHelpers.boxFeature("mount_block", 64.0, 64.0, mountH, 0.0, 0.0, 0.0),
      MechanismHelpers.boxFeature("slide_guide", 52.0, 20.0, slideH, 0.0, slideY, mountH),
      MechanismHelpers.cylinderFeature("driver_body", driverD, driverLen, Vec3(0.0, spindleY, mountH),
        Vec3(0.0, 0.0, 1.0)),
      MechanismHelpers.cylinderFeature("bit_chuck", 22.0, chuckLen, Vec3(0.0, spindleY, chuckZ), Vec3(0.0, 0.0, 1.0)),
      MechanismHelpers.cylinderFeature("nosepiece", noseD, noseLen, Vec3(0.0, spindleY, noseZ), Vec3(0.0, 0.0, 1.0)),
      MechanismHelpers.cylinderFeature("bit_shank", spec.nominalDiameter.toMm(), bitLen, Vec3(0.0, spindleY, bitStartZ),
        Vec3(0.0, 0.0, 1.0))
    ];

    final peakTorque = ratedTorque * 1.4;
    final power = ratedSpindlePower(ratedTorque);
    final current:Current = power / BUS_VOLTAGE;
    final mass = estimatedMass(ratedTorque, params.strokeMm, params.hasVacuumNose);

    final mountPose = MechanismHelpers.poseFacingNegZ(0.0, 0.0, 0.0);
    final bitTipPose = BlueprintPose.translate(0.0, spindleY, MechanismHelpers.round3(bitTipZ));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount", "machinekit.mount", mountPose, [
        "isoPcd" => Number(50.0, Length.DIMENSION),
        "boltCount" => Number(4.0, ""),
        "boltSize" => Text("M6")
      ]),
      BlueprintPort.datum("bit_tip", "machinekit.tcp", bitTipPose, [
        "screwSize" => Text(params.screwSize),
        "maxTorqueNm" => Number(maxTorqueNmVal, Torque.DIMENSION)
      ]),
      BlueprintPort.datum("air_in", "fluid.pneumatic",
        MechanismHelpers.poseFacingPosX(26.0, slideY, mountH + 20.0), [
          "hasVacuumNose" => Boolean(params.hasVacuumNose),
          "fitting" => Text("6mm-push-in")
        ]),
      BlueprintPort.datum("power_in", "electrical.power",
        MechanismHelpers.poseFacingPosY(0.0, spindleY + driverD * 0.5, mountH + 40.0), [
          "voltage" => Number(BUS_VOLTAGE.toVolts(), Voltage.DIMENSION),
          "power" => Number(MechanismHelpers.round3(power.toWatts()), Power.DIMENSION)
        ]),
      BlueprintPort.datum("feeder_in", "machinekit.screw-feeder",
        MechanismHelpers.poseFacingNegX(-noseD * 0.5, spindleY, noseZ + 12.0), [
          "screwSize" => Text(params.screwSize)
        ])
    ];

    final mountBoltFace = BoltedFaceFacet.clamped("mount", mountPose,
      BoltedFaceFacet.boltCircleHoles(Length.mm(50.0), 4, Angle.deg(45.0)), Length.mm(6.6), Length.mm(12.0), {
        size: "M6",
        portName: "mount"
      });
    final motorFacet = MotorDriveFacet('ec-driver-${params.screwSize}', power, ratedTorque, peakTorque,
      RATED_SPEED, MAX_SPEED, false, "IP40", BUS_VOLTAGE, current, "bit_tip", "mount");

    final noseCode = params.hasVacuumNose ? "VAC" : "BLW";
    final sku = 'MK-SCR-${params.screwSize}-${Math.round(maxTorqueNmVal * 10)}DNM-$noseCode';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem(sku,
        'EC Servo Screwdriver Spindle (${params.screwSize}, ${maxTorqueNmVal}Nm max)', 1),
      MechanismHelpers.bomItem('MK-SLD-${Math.round(strokeMmVal)}',
        'Linear Compliance Feed Slide (${Math.round(strokeMmVal)}mm stroke)', 1),
      MechanismHelpers.bomItem('MK-BIT-${params.screwSize}', '${params.screwSize} Hardened Driver Bit & Nosepiece', 1)
    ];

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      mountBoltFace.toFacet()
    ];
    if (params.hasVacuumNose) {
      final suctionArea = vacuumNoseArea(spec);
      facets.push(PneumaticFacet.suction(suctionArea, Torque.nm(0.25), "air_in", "bit_tip").toFacet());
    }
    facets.push(BlueprintFacet("machinekit.screwdriver-spec", [
      "screwSize" => Text(params.screwSize),
      "maxTorqueNm" => Number(maxTorqueNmVal, Torque.DIMENSION),
      "strokeMm" => Number(strokeMmVal, Length.DIMENSION),
      "hasVacuumNose" => Boolean(params.hasVacuumNose),
      "bitTipZMm" => Number(MechanismHelpers.round3(bitTipZ), Length.DIMENSION)
    ]));
    facets.push(BlueprintFacet("materialkit.material", [
      "id" => Text("aluminum-6061"),
      "bit" => Text("tool-steel-s2")
    ]));
    for (f in MechanismHelpers.purchasingAndBomFacets(sku,
      'Automated Screwdriver Head (${params.screwSize}, ${maxTorqueNmVal}Nm)', "make-assembly",
      "MachineKit Fastening", mass, bomItems)) {
      facets.push(f);
    }

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
