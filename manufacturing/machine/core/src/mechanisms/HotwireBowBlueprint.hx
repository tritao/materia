package materia.machine.mechanisms;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.mechanisms.MechanismHelpers.Vec3;
import std.expression.Value;
import std.units.Area;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Voltage;

/** Single-source parameter struct for the CNC hotwire foam-cutting bow blueprint. */
struct HotwireBowParams {
  @:Range(min: 200mm, max: 3000mm) @:Doc(text: "Clear cutting wire span")
  public final wireSpanMm:Length = 1300mm;
  @:Range(min: 20W, max: 1200W) @:Doc(text: "Wire resistive heating power")
  public final wirePowerW:Power = 180W;
  @:Range(min: 0.15mm, max: 1.2mm) @:Doc(text: "NiCr wire diameter")
  public final wireDiameterMm:Length = 0.35mm;
}

/**
 * Pure-data ADR-006 hotwire cutting bow blueprint (`machinekit:hotwire-bow`).
 *
 * Emits non-overlapping left/right insulated anchor blocks, tensioning arms, tension spine, and
 * heated NiCr wire rod; exposes `mount_left`, `mount_right`, `wire_mid`, and `power_in` ports; and
 * attaches `BoltedFaceFacet`s on `mount_left` and `mount_right` plus electrical sizing via `std.units`.
 */
class HotwireBowBlueprint {
  public static inline final ID = "machinekit:hotwire-bow";
  public static inline final LABEL = "CNC Hotwire Cutting Bow";
  public static inline final DEFAULT_VERSION = "1";

  /** NiCr 80/20 nominal electrical resistivity in ohm-metres. */
  static inline final NICR_RESISTIVITY_OHM_M:Float = 1.10e-6;

  static final BLOCK_W:Length = Length.mm(48.0);
  static final BLOCK_D:Length = Length.mm(36.0);
  static final BLOCK_H:Length = Length.mm(44.0);
  static final ARM_THROAT:Length = Length.mm(180.0);

  /** Wire cross-sectional area `pi * (d / 2)^2`. */
  public static function wireCrossSection(diameter:Length):Area {
    final radius = diameter * 0.5;
    return (radius * radius) * Math.PI;
  }

  /** Total wire electrical resistance (ohms) for NiCr 80/20. */
  public static function wireResistanceOhm(span:Length, diameter:Length):Float {
    return NICR_RESISTIVITY_OHM_M * span.toM() / wireCrossSection(diameter).toM2();
  }

  /** Required heating current `sqrt(P / R)`. */
  public static function wireCurrent(span:Length, diameter:Length, power:Power):Current {
    final r = wireResistanceOhm(span, diameter);
    return Current.amps(Math.sqrt(power.toWatts() / r));
  }

  /** Required drive voltage `P / I`. */
  public static function wireVoltage(span:Length, diameter:Length, power:Power):Voltage {
    return power / wireCurrent(span, diameter, power);
  }

  /** Linear heating power density in W/m. */
  public static function linearPowerWPerM(span:Length, power:Power):Float return power.toWatts() / span.toM();

  public static function estimatedMass(span:Length):Mass {
    return Mass.kg(MechanismHelpers.round3(1.1 + span.toM() * 1.45));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<HotwireBowParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid HotwireBowParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final spanMm = MechanismHelpers.clamp(MechanismHelpers.readNumber(inputs, "wireSpanMm", 1300.0), 200.0, 3000.0);
    final powerW = MechanismHelpers.readNumber(inputs, "wirePowerW", 180.0);
    final recommendedPower = MechanismHelpers.clamp(MechanismHelpers.round3(spanMm * 0.14), 20.0, 1200.0);

    final controls:Map<String, FieldControl> = [
      "wirePowerW" => FieldControl(ParameterHints([], 20.0, 1200.0, false), true, true,
        Number(recommendedPower, Power.DIMENSION))
    ];

    final density = linearPowerWPerM(Length.mm(spanMm), Power.watts(powerW));
    final findings:Array<ComponentDiagnostic> = [];
    if (density < 60.0) {
      findings.push(ComponentDiagnostic("hotwire.power.too-low", "wirePowerW",
        'Linear heating density ${MechanismHelpers.round3(density)} W/m is below 60 W/m EPS cutting threshold',
        Warning));
    } else if (density > 350.0) {
      findings.push(ComponentDiagnostic("hotwire.power.burnout-risk", "wirePowerW",
        'Linear heating density ${MechanismHelpers.round3(density)} W/m exceeds 350 W/m safe NiCr wire limit',
        Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<HotwireBowParams>(inputs)
      .mapErr(e -> 'Invalid hotwire bow parameters: $e');

    final spanQty = params.wireSpanMm;
    final diaQty = params.wireDiameterMm;
    final powerQty = params.wirePowerW;
    final span = MechanismHelpers.round3(spanQty.toMm());
    final wireDiaMm = MechanismHelpers.round3(diaQty.toMm());
    final wirePowerWVal = MechanismHelpers.round3(powerQty.toWatts());
    final halfSpan = span * 0.5;
    final bw = BLOCK_W.toMm();
    final bd = BLOCK_D.toMm();
    final bh = BLOCK_H.toMm();
    final armL = ARM_THROAT.toMm();
    final armSection = 24.0;
    final blockCenterY = halfSpan + bd * 0.5;
    final armCenterX = -(bw * 0.5 + armL * 0.5);
    final spineCenterX = -(bw * 0.5 + armL + armSection * 0.5);
    final spineLen = span + bd + armSection;
    final renderedWireD = Math.max(wireDiaMm, 0.2);

    final features:Array<BlueprintFeature> = [
      MechanismHelpers.boxFeature("anchor_left", bw, bd, bh, 0.0, -blockCenterY, -bh * 0.5),
      MechanismHelpers.boxFeature("anchor_right", bw, bd, bh, 0.0, blockCenterY, -bh * 0.5),
      MechanismHelpers.boxFeature("arm_left", armL, armSection, armSection, armCenterX, -blockCenterY,
        -armSection * 0.5),
      MechanismHelpers.boxFeature("arm_right", armL, armSection, armSection, armCenterX, blockCenterY,
        -armSection * 0.5),
      MechanismHelpers.boxFeature("tension_spine", armSection, spineLen, armSection, spineCenterX, 0.0,
        -armSection * 0.5),
      MechanismHelpers.cylinderFeature("hot_wire", renderedWireD, span, Vec3(0.0, -halfSpan, 0.0), Vec3(0.0, 1.0, 0.0))
    ];

    final resistance = wireResistanceOhm(spanQty, diaQty);
    final current = wireCurrent(spanQty, diaQty, powerQty);
    final voltage = wireVoltage(spanQty, diaQty, powerQty);
    final density = linearPowerWPerM(spanQty, powerQty);
    final mass = estimatedMass(spanQty);

    final mountLeftPose = MechanismHelpers.poseFacingNegY(0.0, -(halfSpan + bd), 0.0);
    final mountRightPose = MechanismHelpers.poseFacingPosY(0.0, halfSpan + bd, 0.0);
    final powerInPose = MechanismHelpers.poseFacingNegX(-(bw * 0.5 + armL + armSection), 0.0, 0.0);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount_left", "machinekit.mount", mountLeftPose, [
        "side" => Text("left")
      ]),
      BlueprintPort.datum("mount_right", "machinekit.mount", mountRightPose, [
        "side" => Text("right")
      ]),
      BlueprintPort.datum("wire_mid", "machinekit.tool-datum", BlueprintPose.identity(), [
        "wireSpanMm" => Number(span, Length.DIMENSION),
        "wireDiameterMm" => Number(wireDiaMm, Length.DIMENSION),
        "wirePowerW" => Number(wirePowerWVal, Power.DIMENSION),
        "linearPowerWPerM" => Number(MechanismHelpers.round3(density), "")
      ]),
      BlueprintPort.datum("power_in", "electrical.power", powerInPose, [
        "power" => Number(wirePowerWVal, Power.DIMENSION),
        "voltage" => Number(MechanismHelpers.round3(voltage.toVolts()), Voltage.DIMENSION),
        "current" => Number(MechanismHelpers.round3(current.toAmps()), Current.DIMENSION)
      ])
    ];

    final leftBoltFace = BoltedFaceFacet.clamped("mount_left", mountLeftPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(28.0), Length.mm(24.0)), Length.mm(5.5), Length.mm(12.0), {
        size: "M5",
        portName: "mount_left"
      });
    final rightBoltFace = BoltedFaceFacet.clamped("mount_right", mountRightPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(28.0), Length.mm(24.0)), Length.mm(5.5), Length.mm(12.0), {
        size: "M5",
        portName: "mount_right"
      });

    final sku = 'MK-HWB-${Math.round(span)}MM-${Math.round(wirePowerWVal)}W';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem("MK-HWB-ANC-PEEK", "PEEK Insulated Wire Anchor Block", 2),
      MechanismHelpers.bomItem('MK-HWB-SPN-${Math.round(span)}',
        'Spring-Tensioned Aluminium Bow Frame (${Math.round(span)}mm span)', 1),
      MechanismHelpers.bomItem('MK-NICR-${Math.round(wireDiaMm * 100)}',
        'NiCr 80/20 Resistance Wire (${wireDiaMm}mm dia x ${Math.round(span)}mm)', 1)
    ];

    final facets:Array<BlueprintFacet> = [
      leftBoltFace.toFacet(),
      rightBoltFace.toFacet(),
      BlueprintFacet("machinekit.hotwire-spec", [
        "wireSpanMm" => Number(span, Length.DIMENSION),
        "wireDiameterMm" => Number(wireDiaMm, Length.DIMENSION),
        "wirePowerW" => Number(wirePowerWVal, Power.DIMENSION),
        "wireResistanceOhm" => Number(MechanismHelpers.round3(resistance), ""),
        "driveVoltageV" => Number(MechanismHelpers.round3(voltage.toVolts()), Voltage.DIMENSION),
        "driveCurrentA" => Number(MechanismHelpers.round3(current.toAmps()), Current.DIMENSION),
        "linearPowerWPerM" => Number(MechanismHelpers.round3(density), "")
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "insulators" => Text("peek-natural"),
        "wire" => Text("nichrome-80-20")
      ])
    ].concat(MechanismHelpers.purchasingAndBomFacets(sku,
      'CNC Hotwire Cutting Bow (${Math.round(span)}mm span, ${Math.round(wirePowerWVal)}W)', "make-assembly",
      "MachineKit Thermal", mass, bomItems));

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
