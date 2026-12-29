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
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Pressure;

/** Single-source parameter struct for the hydraulic press brake ram blueprint. */
struct PressRamParams {
  @:Range(min: 600mm, max: 4000mm) @:Doc(text: "Clear bending width along X")
  public final bendWidthMm:Length = 1250mm;
  @:Range(min: 10.0, max: 300.0) @:Doc(text: "Press nominal bending capacity (metric tonnes)")
  public final tonnageT:Float = 35.0;
  @:Range(min: 60mm, max: 350mm) @:Doc(text: "Maximum vertical ram stroke")
  public final strokeMm:Length = 140mm;
  @:Range(min: 0mm, max: 350mm) @:Doc(text: "Downward ram position from TDC")
  public final ramPosMm:Length = 0mm;
  @:Range(min: 6mm, max: 100mm) @:Doc(text: "Lower V-die opening width")
  public final vDieOpeningMm:Length = 16mm;
}

/**
 * Pure-data ADR-006 hydraulic press brake ram blueprint (`machinekit:press-ram`).
 *
 * Dynamically clamps `ramPosMm` to `[0, strokeMm]` in `describe()`, builds non-overlapping C-frame
 * side cheeks, lower V-die bed, moving upper ram, punch blade, crown tie, and dual hydraulic
 * cylinders while always maintaining a clear positive daylight opening between punch tip and V-die
 * bed, computes bending force in `std.units.Force`, and attaches `BoltedFaceFacet`s + BOM items.
 */
class PressRamBlueprint {
  public static inline final ID = "machinekit:press-ram";
  public static inline final LABEL = "Hydraulic Press Brake Ram";
  public static inline final DEFAULT_VERSION = "1";

  static inline final GRAVITY_MPS2:Float = 9.80665;
  static inline final MIN_SHUT_DAYLIGHT_MM:Float = 10.0;
  static final NOMINAL_HYDRAULIC_PRESSURE:Pressure = Pressure.mpa(22.0);

  /** Rated bending force in `std.units.Force` (`tonnageT * 1000 kg * g`). */
  public static function bendingForce(tonnageT:Float):Force return Force.n(tonnageT * 1000.0 * GRAVITY_MPS2);

  /** Clear vertical daylight opening between punch tip and V-die top surface. */
  public static function daylightOpening(stroke:Length, ramPos:Length):Length
    return stroke + Length.mm(MIN_SHUT_DAYLIGHT_MM) - ramPos;

  /** Required combined hydraulic cylinder bore area `bendingForce / pressure`. */
  public static function requiredCylinderArea(tonnageT:Float, ?pressure:Pressure):Area
    return bendingForce(tonnageT) / (pressure ?? NOMINAL_HYDRAULIC_PRESSURE);

  public static function estimatedMass(bendWidth:Length, tonnageT:Float):Mass {
    return Mass.kg(MechanismHelpers.round3(420.0 + bendWidth.toM() * 380.0 + tonnageT * 26.0));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<PressRamParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid PressRamParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final strokeMm = MechanismHelpers.clamp(MechanismHelpers.readNumber(inputs, "strokeMm", 140.0), 60.0, 350.0);
    final ramPosMm = MechanismHelpers.readNumber(inputs, "ramPosMm", 0.0);
    final tonnageT = MechanismHelpers.readNumber(inputs, "tonnageT", 35.0);
    final vDieMm = MechanismHelpers.readNumber(inputs, "vDieOpeningMm", 16.0);

    final controls:Map<String, FieldControl> = [
      "ramPosMm" => FieldControl(ParameterHints([], 0.0, strokeMm, false), true, true,
        Number(0.0, Length.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (ramPosMm >= strokeMm) {
      findings.push(ComponentDiagnostic("press-ram.ram.bottom-dead-center", "ramPosMm",
        'Ram at bottom dead center (ramPosMm = ${ramPosMm} mm, remaining shut clearance ${MIN_SHUT_DAYLIGHT_MM} mm)',
        Warning));
    }
    if (vDieMm < 10.0 && tonnageT > 80.0) {
      findings.push(ComponentDiagnostic("press-ram.vdie.overloaded", "vDieOpeningMm",
        'Narrow V-die opening (${vDieMm} mm) under ${tonnageT} t capacity risks tooling overload', Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<PressRamParams>(inputs)
      .mapErr(e -> 'Invalid press ram parameters: $e');

    final w = MechanismHelpers.round3(params.bendWidthMm.toMm());
    final strokeMmVal = MechanismHelpers.round3(params.strokeMm.toMm());
    final ramPosMmVal = MechanismHelpers.round3(params.ramPosMm.toMm());
    final vDieOpeningMmVal = MechanismHelpers.round3(params.vDieOpeningMm.toMm());
    final halfW = w * 0.5;
    final cheekT = MechanismHelpers.clamp(32.0 + params.tonnageT * 0.35, 32.0, 120.0);
    final frameDepth = MechanismHelpers.clamp(420.0 + params.tonnageT * 2.5, 420.0, 1000.0);
    final bedH = MechanismHelpers.clamp(520.0 + params.tonnageT * 1.4, 520.0, 820.0);
    final dieH = MechanismHelpers.clamp(50.0 + vDieOpeningMmVal * 1.2, 55.0, 150.0);
    final dieTopZ = bedH + dieH;
    final daylight = daylightOpening(params.strokeMm, params.ramPosMm).toMm();
    final punchH = 85.0;
    final ramH = MechanismHelpers.clamp(240.0 + params.tonnageT * 1.5, 240.0, 560.0);
    final punchBottomZ = dieTopZ + daylight;
    final ramBottomZ = punchBottomZ + punchH;
    final maxRamTopZ = dieTopZ + strokeMmVal + MIN_SHUT_DAYLIGHT_MM + punchH + ramH;
    final crownH = 120.0;
    final totalH = maxRamTopZ + crownH + 20.0;
    final cylD = MechanismHelpers.clamp(80.0 + params.tonnageT * 0.9, 80.0, 240.0);
    final cylLen = strokeMmVal + 160.0;
    final cheekCenterX = halfW + cheekT * 0.5;
    final cheekCenterY = frameDepth * 0.25;
    final dieDepth = Math.max(vDieOpeningMmVal * 3.0, 56.0);

    final features:Array<BlueprintFeature> = [
      // C-frame side cheeks strictly outside [-halfW, +halfW]
      MechanismHelpers.boxFeature("cheek_left", cheekT, frameDepth, totalH, -cheekCenterX, cheekCenterY, 0.0),
      MechanismHelpers.boxFeature("cheek_right", cheekT, frameDepth, totalH, cheekCenterX, cheekCenterY, 0.0),
      // Lower bed + V-die block strictly between cheeks
      MechanismHelpers.boxFeature("lower_bed", w, 180.0, bedH, 0.0, 0.0, 0.0),
      MechanismHelpers.boxFeature("v_die", w, dieDepth, dieH, 0.0, 0.0, bedH),
      // Moving punch blade + upper ram separated from V-die by clear positive daylight opening
      MechanismHelpers.boxFeature("punch_blade", w, 26.0, punchH, 0.0, 0.0, punchBottomZ),
      MechanismHelpers.boxFeature("upper_ram", w, 120.0, ramH, 0.0, 0.0, ramBottomZ),
      // Upper crown tie strictly above maxRamTopZ + 20mm clearance
      MechanismHelpers.boxFeature("crown_tie", w, 140.0, crownH, 0.0, frameDepth * 0.45, totalH - crownH),
      // Dual hydraulic actuation cylinders mounted atop the side cheeks
      MechanismHelpers.cylinderFeature("cylinder_left", cylD, cylLen, Vec3(-cheekCenterX, 0.0, totalH),
        Vec3(0.0, 0.0, 1.0)),
      MechanismHelpers.cylinderFeature("cylinder_right", cylD, cylLen, Vec3(cheekCenterX, 0.0, totalH),
        Vec3(0.0, 0.0, 1.0))
    ];

    final force = bendingForce(params.tonnageT);
    final cylArea = requiredCylinderArea(params.tonnageT);
    final mass = estimatedMass(params.bendWidthMm, params.tonnageT);

    final dieDatumPose = BlueprintPose.translate(0.0, 0.0, MechanismHelpers.round3(dieTopZ));
    final backgaugePose = MechanismHelpers.poseFacingPosY(0.0, 90.0, bedH * 0.85);
    final outerX = halfW + cheekT;

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("floor_mount", "machinekit.mount", BlueprintPose.identity(), [
        "overallWidthMm" => Number(MechanismHelpers.round3(w + 2.0 * cheekT), Length.DIMENSION),
        "frameDepthMm" => Number(MechanismHelpers.round3(frameDepth), Length.DIMENSION)
      ]),
      BlueprintPort.datum("die_datum", "machinekit.die-datum", dieDatumPose, [
        "bendWidthMm" => Number(w, Length.DIMENSION),
        "vDieOpeningMm" => Number(vDieOpeningMmVal, Length.DIMENSION),
        "daylightMm" => Number(MechanismHelpers.round3(daylight), Length.DIMENSION),
        "bendingForceN" => Number(MechanismHelpers.round3(force.toN()), Force.DIMENSION)
      ]),
      BlueprintPort.datum("backgauge_mount", "machinekit.backgauge-mount", backgaugePose, [
        "bendWidthMm" => Number(w, Length.DIMENSION)
      ]),
      BlueprintPort.datum("hydraulic_in", "fluid.hydraulic",
        MechanismHelpers.poseFacingPosX(outerX, cheekCenterY, totalH * 0.75), [
          "nominalPressureMpa" => Number(NOMINAL_HYDRAULIC_PRESSURE.toMpa(), Pressure.DIMENSION),
          "bendingForceN" => Number(MechanismHelpers.round3(force.toN()), Force.DIMENSION)
        ]),
      BlueprintPort.datum("power_in", "electrical.power",
        MechanismHelpers.poseFacingNegX(-outerX, cheekCenterY, Math.min(900.0, totalH * 0.5)), [
          "tonnageT" => Number(params.tonnageT, "")
        ])
    ];

    final floorBoltFace = BoltedFaceFacet.clamped("floor_mount", BlueprintPose.identity(),
      BoltedFaceFacet.rectangularHoles(Length.mm(w + cheekT), Length.mm(frameDepth * 0.8)), Length.mm(18.0),
      Length.mm(30.0), {size: "M16", washer: true, portName: "floor_mount"});
    final backgaugeBoltFace = BoltedFaceFacet.tapped("backgauge_mount", backgaugePose,
      BoltedFaceFacet.rectangularHoles(Length.mm(Math.max(w - 200.0, 260.0)), Length.mm(120.0)), "M10",
      Length.mm(18.0), Length.mm(36.0), {material: Steel, rated: true, portName: "backgauge_mount"});

    final sku = 'MK-PRB-${Math.round(w)}MM-${Math.round(params.tonnageT)}T';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem('MK-PRB-CHK-${Math.round(params.tonnageT)}T',
        'C-Frame Welded Steel Side Cheek (${Math.round(cheekT)}mm plate)', 2),
      MechanismHelpers.bomItem('MK-PRB-RAM-${Math.round(w)}', 'Machined Upper Bending Ram (${Math.round(w)}mm)', 1),
      MechanismHelpers.bomItem('MK-PRB-VDIE-V${Math.round(vDieOpeningMmVal)}',
        'Hardened V${Math.round(vDieOpeningMmVal)} Lower Die Set (${Math.round(w)}mm)', 1),
      MechanismHelpers.bomItem('MK-HYD-CYL-${Math.round(cylD)}',
        'Synchronized Proportional Hydraulic Cylinder (${Math.round(strokeMmVal)}mm stroke)', 2)
    ];

    final facets:Array<BlueprintFacet> = [
      floorBoltFace.toFacet(),
      backgaugeBoltFace.toFacet(),
      BlueprintFacet("machinekit.press-spec", [
        "bendWidthMm" => Number(w, Length.DIMENSION),
        "tonnageT" => Number(params.tonnageT, ""),
        "bendingForceN" => Number(MechanismHelpers.round3(force.toN()), Force.DIMENSION),
        "bendingForceKn" => Number(MechanismHelpers.round3(force.toKn()), ""),
        "strokeMm" => Number(strokeMmVal, Length.DIMENSION),
        "ramPosMm" => Number(ramPosMmVal, Length.DIMENSION),
        "daylightMm" => Number(MechanismHelpers.round3(daylight), Length.DIMENSION),
        "punchBottomZMm" => Number(MechanismHelpers.round3(punchBottomZ), Length.DIMENSION),
        "dieTopZMm" => Number(MechanismHelpers.round3(dieTopZ), Length.DIMENSION),
        "vDieOpeningMm" => Number(vDieOpeningMmVal, Length.DIMENSION),
        "requiredCylinderAreaMm2" => Number(MechanismHelpers.round3(cylArea.toMm2()), Area.DIMENSION)
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("steel-s355"),
        "tooling" => Text("steel-42crmo4")
      ])
    ].concat(MechanismHelpers.purchasingAndBomFacets(sku,
      'Hydraulic Press Brake Ram (${Math.round(w)}mm, ${Math.round(params.tonnageT)}t / ${MechanismHelpers.round3(force.toKn())} kN)',
      "make-assembly", "MachineKit Forming", mass, bomItems));

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
