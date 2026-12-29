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
import std.expression.Value;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the CNC milling spindle head blueprint. */
struct MillHeadParams {
  @:Choice(values: "ISO20,BT30") @:Doc(text: "Spindle toolholder taper standard")
  public final taper:String = "BT30";
  @:Range(min: 500W, max: 11000W) @:Doc(text: "Continuous spindle power")
  public final powerW:Power = 2200W;
  @:Range(min: 3000rpm, max: 30000rpm) @:Doc(text: "Maximum spindle speed (RPM)")
  public final maxRpm:AngularVelocity = 12000rpm;
  @:Range(min: 40mm, max: 250mm) @:Doc(text: "Quill Z-axis vertical travel")
  public final quillTravelMm:Length = 120mm;
  @:Doc(text: "Include pneumatic power drawbar")
  public final hasDrawbar:Bool = true;
}

/**
 * Pure-data ADR-006 CNC milling spindle head blueprint (`machinekit:mill-head`).
 *
 * Emits non-overlapping cast head block, cartridge spindle housing, taper nose, spindle drive
 * motor, and optional pneumatic power drawbar; computes rated torque via `Power / AngularVelocity`
 * using `std.units`; and attaches `MotorDriveFacet`, `BoltedFaceFacet` on `mount`, optional
 * `PneumaticFacet`, and BOM items.
 */
class MillHeadBlueprint {
  public static inline final ID = "machinekit:mill-head";
  public static inline final LABEL = "CNC Milling Spindle Head";
  public static inline final DEFAULT_VERSION = "1";

  static final BUS_VOLTAGE:Voltage = Voltage.volts(230.0);
  static final AIR_BLAST_PRESSURE:Pressure = Pressure.kpa(650.0);

  public static function taperChoices():Array<String> return ["ISO20", "BT30"];

  /** Rated constant-torque knee speed (50% of max spindle speed). */
  public static function ratedSpindleSpeed(maxSpeed:AngularVelocity):AngularVelocity return maxSpeed * 0.5;

  /** Continuous rated spindle torque `Power / AngularVelocity` via `std.units`. */
  public static function ratedSpindleTorque(power:Power, maxSpeed:AngularVelocity):Torque
    return power / ratedSpindleSpeed(maxSpeed);

  public static function estimatedMass(taper:String, power:Power, hasDrawbar:Bool):Mass {
    final baseKg = taper == "BT30" ? 24.0 : 11.5;
    final powerKg = power.toKw() * 3.8;
    final drawbarKg = if (hasDrawbar)(if (taper == "BT30") 5.2 else 2.6) else 0.0;
    return Mass.kg(MechanismHelpers.round3(baseKg + powerKg + drawbarKg));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<MillHeadParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid MillHeadParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final taper = MechanismHelpers.readText(inputs, "taper", "BT30");
    final hasDrawbar = MechanismHelpers.readBool(inputs, "hasDrawbar", true);
    final isBt30 = taper == "BT30";

    final minPower = isBt30 ? 1500.0 : 500.0;
    final maxPower = isBt30 ? 11000.0 : 3000.0;
    final defPower = isBt30 ? 2200.0 : 1500.0;
    final minRpm = isBt30 ? 3000.0 : 6000.0;
    final maxRpmLimit = isBt30 ? 18000.0 : 30000.0;
    final defRpm = isBt30 ? 12000.0 : 24000.0;

    final controls:Map<String, FieldControl> = [
      "taper" => FieldControl(ParameterHints(taperChoices(), null, null, false), true, true, Text("BT30")),
      "powerW" => FieldControl(ParameterHints([], minPower, maxPower, false), true, true,
        Number(defPower, Power.DIMENSION)),
      "maxRpm" => FieldControl(ParameterHints([], minRpm, maxRpmLimit, false), true, true,
        Number(defRpm, AngularVelocity.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!taperChoices().contains(taper)) {
      findings.push(ComponentDiagnostic("mill-head.taper.unknown", "taper", 'Unknown spindle taper "$taper"',
        Error));
    }
    if (isBt30 && !hasDrawbar) {
      findings.push(ComponentDiagnostic("mill-head.drawbar.manual", "hasDrawbar",
        "BT30 spindle configured without pneumatic power drawbar; manual tool changes required", Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<MillHeadParams>(inputs)
      .mapErr(e -> 'Invalid mill head parameters: $e');
    if (!taperChoices().contains(params.taper)) {
      return Err('Unknown spindle taper "${params.taper}"');
    }

    final power = params.powerW;
    final maxSpeed = params.maxRpm;
    final powerWVal = MechanismHelpers.round3(power.toWatts());
    final maxRpmVal = MechanismHelpers.round3(maxSpeed.toRpm());
    final quillTravelMmVal = MechanismHelpers.round3(params.quillTravelMm.toMm());

    final isBt30 = params.taper == "BT30";
    final headW = isBt30 ? 160.0 : 120.0;
    final headD = isBt30 ? 190.0 : 145.0;
    final headH = isBt30 ? 210.0 : 165.0;
    final spindleD = isBt30 ? 90.0 : 62.0;
    final noseD = isBt30 ? 56.0 : 38.0;
    final noseLen = isBt30 ? 42.0 : 30.0;
    final cartridgeLen = MechanismHelpers.clamp(quillTravelMmVal * 0.45 + 50.0, 65.0, 150.0);
    final motorLen = isBt30 ? 135.0 : 105.0;
    final motorD = spindleD * 1.05;
    final drawbarH = isBt30 ? 95.0 : 72.0;
    final drawbarD = isBt30 ? 84.0 : 60.0;
    final spindleY = headD * 0.62;
    final noseTipZ = -(cartridgeLen + noseLen);

    final features:Array<BlueprintFeature> = [
      MechanismHelpers.boxFeature("head_casting", headW, headD, headH, 0.0, headD * 0.5, 0.0),
      MechanismHelpers.cylinderFeature("spindle_cartridge", spindleD, cartridgeLen, Vec3(0.0, spindleY, 0.0),
        Vec3(0.0, 0.0, -1.0)),
      MechanismHelpers.cylinderFeature("taper_nose", noseD, noseLen, Vec3(0.0, spindleY, -cartridgeLen),
        Vec3(0.0, 0.0, -1.0)),
      MechanismHelpers.cylinderFeature("spindle_motor", motorD, motorLen, Vec3(0.0, spindleY, headH),
        Vec3(0.0, 0.0, 1.0))
    ];
    if (params.hasDrawbar) {
      features.push(MechanismHelpers.cylinderFeature("power_drawbar", drawbarD, drawbarH,
        Vec3(0.0, spindleY, headH + motorLen), Vec3(0.0, 0.0, 1.0)));
    }

    final ratedSpeed = ratedSpindleSpeed(maxSpeed);
    final ratedTorque = ratedSpindleTorque(power, maxSpeed);
    final peakTorque = ratedTorque * 1.5;
    final current:Current = power / BUS_VOLTAGE;
    final mass = estimatedMass(params.taper, power, params.hasDrawbar);

    final mountPose = MechanismHelpers.poseFacingNegY(0.0, 0.0, headH * 0.5);
    final nosePose = MechanismHelpers.poseFacingNegZ(0.0, spindleY, noseTipZ);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount", "machinekit.mount", mountPose, [
        "widthMm" => Number(headW, Length.DIMENSION),
        "heightMm" => Number(headH, Length.DIMENSION)
      ]),
      BlueprintPort.datum("spindle_nose", "machinekit.spindle-nose", nosePose, [
        "taper" => Text(params.taper),
        "maxRpm" => Number(maxRpmVal, ""),
        "powerW" => Number(powerWVal, Power.DIMENSION),
        "quillTravelMm" => Number(quillTravelMmVal, Length.DIMENSION)
      ]),
      BlueprintPort.datum("power_in", "electrical.power",
        MechanismHelpers.poseFacingPosX(headW * 0.5, headD * 0.35, headH * 0.75), [
          "voltage" => Number(BUS_VOLTAGE.toVolts(), Voltage.DIMENSION),
          "power" => Number(powerWVal, Power.DIMENSION),
          "ratedCurrent" => Number(MechanismHelpers.round3(current.toAmps()), Current.DIMENSION)
        ]),
      BlueprintPort.datum("air_blast", "fluid.pneumatic",
        MechanismHelpers.poseFacingNegX(-headW * 0.5, spindleY, 32.0), [
          "hasDrawbar" => Boolean(params.hasDrawbar),
          "nominalPressureKpa" => Number(AIR_BLAST_PRESSURE.toKpa(), Pressure.DIMENSION)
        ])
    ];

    final mountBoltSize = isBt30 ? "M10" : "M8";
    final mountClearance = isBt30 ? Length.mm(11.0) : Length.mm(9.0);
    final mountBoltFace = BoltedFaceFacet.clamped("mount", mountPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(headW - 40.0), Length.mm(headH - 44.0)), mountClearance,
      Length.mm(24.0), {size: mountBoltSize, washer: true, portName: "mount"});
    final motorFacet = MotorDriveFacet('spindle-${params.taper}', power, ratedTorque, peakTorque, ratedSpeed,
      maxSpeed, false, "IP54", BUS_VOLTAGE, current, "spindle_nose", "mount");

    final drawbarCode = params.hasDrawbar ? "PDB" : "MAN";
    final sku =
      'MK-MLH-${params.taper}-${Math.round(powerWVal)}W-${Math.round(maxRpmVal / 1000)}K-$drawbarCode';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem('MK-MLH-CAST-${params.taper}', 'Cast Iron Milling Head Block (${params.taper})', 1),
      MechanismHelpers.bomItem('MK-SPN-${params.taper}-${Math.round(powerWVal)}W',
        '${params.taper} Cartridge Spindle Assembly (${Math.round(powerWVal)}W, ${Math.round(maxRpmVal)} RPM)',
        1)
    ];
    if (params.hasDrawbar) {
      bomItems.push(MechanismHelpers.bomItem('MK-PDB-${params.taper}',
        'Pneumatic Power Drawbar Cylinder (${params.taper})', 1));
    }

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      mountBoltFace.toFacet()
    ];
    if (params.hasDrawbar) {
      facets.push(PneumaticFacet.vacuumActuator("air_blast").toFacet());
    }
    facets.push(BlueprintFacet("machinekit.spindle-spec", [
      "taper" => Text(params.taper),
      "powerW" => Number(powerWVal, Power.DIMENSION),
      "maxRpm" => Number(maxRpmVal, ""),
      "ratedTorqueNm" => Number(MechanismHelpers.round3(ratedTorque.toNm()), Torque.DIMENSION),
      "quillTravelMm" => Number(quillTravelMmVal, Length.DIMENSION),
      "hasDrawbar" => Boolean(params.hasDrawbar)
    ]));
    facets.push(BlueprintFacet("materialkit.material", [
      "id" => Text("cast-iron-gg25"),
      "spindle" => Text("steel-4140")
    ]));
    for (f in MechanismHelpers.purchasingAndBomFacets(sku,
      'CNC Milling Spindle Head (${params.taper}, ${Math.round(powerWVal)}W, ${Math.round(maxRpmVal)} RPM)',
      "make-assembly", "MachineKit Machining", mass, bomItems)) {
      facets.push(f);
    }

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
