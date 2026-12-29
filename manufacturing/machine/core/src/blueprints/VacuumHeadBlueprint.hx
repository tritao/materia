package materia.machine.blueprints;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.PneumaticFacet;
import std.expression.Value;
import std.units.Angle;
import std.units.Area;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Pressure;
import std.units.Torque;

/** Single-source parameter struct for the reusable multi-cup vacuum end-effector blueprint. */
struct VacuumHeadParams {
  @:Range(min: 1, max: 8) @:Doc(text: "Number of vacuum suction cups in the array")
  public final cupCount:Int = 4;
  @:Range(min: 10mm, max: 50mm) @:Doc(text: "Suction cup lip diameter")
  public final cupDiameterMm:Length = 30mm;
  @:Range(min: 10kPa, max: 95kPa) @:Doc(text: "Operating gauge vacuum level")
  public final vacuumKpa:Pressure = 65kPa;
  @:Doc(text: "Include integrated yaw rotation collar above the manifold")
  public final hasYawAxis:Bool = false;
}

/**
 * Reusable pure-data vacuum suction end-effector head (`machinekit:vacuum-head`).
 *
 * Emits non-overlapping `FeatureGraph` geometry (optional yaw collar, distribution manifold block,
 * stems, and suction cup array), `mount` / `vacuum_in` / `pick_tcp` `DatumFrame` ports, MK1
 * `PneumaticFacet.suction` + `PneumaticFacet.vacuumValve` facets, and `BoltedFaceFacet` on `mount`.
 */
class VacuumHeadBlueprint {
  public static inline final ID = "machinekit:vacuum-head";
  public static inline final LABEL = "Vacuum Head";
  public static inline final DEFAULT_VERSION = "1";

  static final MANIFOLD_HEIGHT:Length = Length.mm(26.0);
  static final YAW_COLLAR_HEIGHT:Length = Length.mm(32.0);
  static final YAW_COLLAR_DIAMETER:Length = Length.mm(60.0);
  static final STEM_HEIGHT:Length = Length.mm(12.0);
  static final CUP_CLEARANCE_GAP:Length = Length.mm(16.0);
  static final LOW_VACUUM_THRESHOLD:Pressure = Pressure.kpa(30.0);
  static final GRAVITY_MPS2:Float = 9.80665;
  static final SAFETY_FACTOR:Float = 2.0;

  /** Effective suction area of a single circular cup of diameter `cupDiameter`. */
  public static function singleCupArea(cupDiameter:Length):Area {
    final radiusMm = cupDiameter.toMm() * 0.5;
    return Area.mm2(Math.PI * radiusMm * radiusMm);
  }

  /** Total effective suction area across `cupCount` circular cups of diameter `cupDiameter`. */
  public static function effectiveSuctionArea(cupCount:Int, cupDiameter:Length):Area
    return singleCupArea(cupDiameter) * cupCount;

  /** Theoretical axial holding force at `vacuum` via `PneumaticFacet.holdingForceAt`. */
  public static function holdingForce(cupCount:Int, cupDiameter:Length, vacuum:Pressure):Force {
    final cupFacet = PneumaticFacet.suction(singleCupArea(cupDiameter), null, "vacuum_in", "pick_tcp");
    final perCup = cupFacet.holdingForceAt(vacuum) ?? Force.zero();
    return perCup * cupCount;
  }

  /** Safe lifting payload mass with 2.0x safety factor. */
  public static function safePayload(holdingForceN:Force):Mass
    return Mass.kg(holdingForceN.toN() / (GRAVITY_MPS2 * SAFETY_FACTOR));

  /** Create a pure-data `ComponentDescriptor` for the vacuum head. */
  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<VacuumHeadParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid VacuumHeadParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final cupCount = Math.round(readNumber(inputs, "cupCount", 4.0));
    final cupDia = readNumber(inputs, "cupDiameterMm", 30.0);
    final vacuumKpa = readNumber(inputs, "vacuumKpa", 65.0);

    final controls:Map<String, FieldControl> = [
      "cupCount" => FieldControl(ParameterHints([], 1.0, 8.0, false), true, true, Number(4.0, "")),
      "cupDiameterMm" => FieldControl(ParameterHints([], 10.0, 50.0, false), true, true,
        Number(30.0, Length.DIMENSION)),
      "vacuumKpa" => FieldControl(ParameterHints([], 10.0, 95.0, false), true, true,
        Number(65.0, Pressure.DIMENSION)),
      "hasYawAxis" => FieldControl(ParameterHints(), true, true, Boolean(false))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final lowVac = lowVacuumFinding(Pressure.kpa(vacuumKpa));
    if (lowVac != null) findings.push(lowVac);
    final oversized = oversizedArrayFinding(cupCount, Length.mm(cupDia));
    if (oversized != null) findings.push(oversized);
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<VacuumHeadParams>(inputs)
      .mapErr(e -> 'Invalid vacuum head parameters: $e');

    if (params.cupCount < 1 || params.cupCount > 8) {
      return Err('Vacuum head cupCount (${params.cupCount}) must be between 1 and 8');
    }

    final cupDia = params.cupDiameterMm;
    final vacuum = params.vacuumKpa;
    final cupDiaMm = cupDia.toMm();
    final vacuumKpaVal = vacuum.toKpa();

    final rows = params.cupCount <= 2 ? 1 : 2;
    final cols = params.cupCount <= 2 ? params.cupCount : Math.ceil(params.cupCount / 2.0);
    final pitch = cupDiaMm + CUP_CLEARANCE_GAP.toMm();
    final manifoldW = round3(Math.max(80.0, (cols - 1) * pitch + cupDiaMm + 20.0));
    final manifoldD = round3(Math.max(60.0, (rows - 1) * pitch + cupDiaMm + 20.0));
    final manifoldH = MANIFOLD_HEIGHT.toMm();
    final yawH = params.hasYawAxis ? YAW_COLLAR_HEIGHT.toMm() : 0.0;
    final stemH = STEM_HEIGHT.toMm();
    final cupH = round3(Math.max(12.0, cupDiaMm * 0.45));

    final zManifoldTop = -yawH;
    final zManifoldBottom = zManifoldTop - manifoldH;
    final zCupTop = zManifoldBottom - stemH;
    final zPickTip = round3(zCupTop - cupH);
    final stemDia = round3(Math.min(12.0, cupDiaMm * 0.4));

    final features:Array<BlueprintFeature> = [];

    // Optional yaw collar directly beneath mount plane Z = 0: Z in [-yawH, 0].
    if (params.hasYawAxis) {
      features.push(cylinderZ("yaw_collar", 0.0, 0.0, -yawH, 0.0, YAW_COLLAR_DIAMETER.toMm()));
    }

    // Distribution manifold block: Z in [zManifoldBottom, zManifoldTop].
    features.push(box("manifold", manifoldW, manifoldD, manifoldH, 0.0, 0.0, zManifoldBottom));

    // Non-overlapping stem + suction cup array below manifold.
    for (i in 0...params.cupCount) {
      final r = if (rows == 1) 0 else if (i < cols) 0 else 1;
      final inRow = if (rows == 1) params.cupCount else if (r == 0) cols else params.cupCount - cols;
      final c = r == 0 ? i : i - cols;
      final cx = round3((c - (inRow - 1) * 0.5) * pitch);
      final cy = rows == 1 ? 0.0 : round3((r == 0 ? -pitch * 0.5 : pitch * 0.5));
      features.push(cylinderZ('stem_$i', cx, cy, zCupTop, zManifoldBottom, stemDia));
      features.push(cylinderZ('cup_$i', cx, cy, zPickTip, zCupTop, cupDiaMm));
    }

    // Exact outer-surface DatumFrame ports.
    final mountPose = BlueprintPose.identity();
    final vacuumInPose = BlueprintPose(0.0, round3(manifoldD * 0.5), round3(zManifoldTop - manifoldH * 0.5),
      -1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0);
    final pickTcpPose = BlueprintPose(0.0, 0.0, zPickTip, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);

    final perCupArea = singleCupArea(cupDia);
    final effectiveArea = perCupArea * params.cupCount;
    final perCupMoment = Torque.nm(round3(Math.max(0.25, perCupArea.toMm2() * 0.0015)));
    final cupSuctionFacets:Array<PneumaticFacet> = [
      for (_ in 0...params.cupCount) PneumaticFacet.suction(perCupArea, perCupMoment, "vacuum_in", "pick_tcp")
    ];
    final valveFacet = PneumaticFacet.vacuumValve("vacuum_in");
    var holdingForceVal = Force.zero();
    for (cupFacet in cupSuctionFacets) {
      holdingForceVal = holdingForceVal + (cupFacet.holdingForceAt(vacuum) ?? Force.zero());
    }
    final safePayloadMass = safePayload(holdingForceVal);
    final estMass = Mass.kg(0.35 + (manifoldW * manifoldD * manifoldH) * 2.7e-6 + params.cupCount * 0.045
      + (params.hasYawAxis ? 0.42 : 0.0));
    final overallHeight = round3(Math.abs(zPickTip));
    final sku = partNumber(params);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount", "machinekit.tool-mount", mountPose, [
        "pcd" => Number(50.0, Length.DIMENSION),
        "hasYawAxis" => Boolean(params.hasYawAxis)
      ]),
      BlueprintPort.datum("vacuum_in", "machinekit.pneumatic.vacuum", vacuumInPose, [
        "service" => Text("pneumatic.vacuum"),
        "fitting" => Text("G1/8-BSP"),
        "operatingVacuumKpa" => Number(round3(vacuumKpaVal), Pressure.DIMENSION)
      ]),
      BlueprintPort.datum("pick_tcp", "machinekit.tcp.vacuum", pickTcpPose, [
        "cupCount" => Number(params.cupCount, ""),
        "cupDiameterMm" => Number(round3(cupDiaMm), Length.DIMENSION),
        "holdingForceN" => Number(round3(holdingForceVal.toN()), Force.DIMENSION)
      ])
    ];

    final mountBoltedFace = BoltedFaceFacet.clamped("mount", mountPose,
      BoltedFaceFacet.boltCircleHoles(Length.mm(50.0), 4, Angle.deg(45.0)), Length.mm(5.5), Length.mm(10.0), {
        size: "M5",
        portName: "mount"
      });

    final facets:Array<BlueprintFacet> = [for (cupFacet in cupSuctionFacets) cupFacet.toFacet()];
    facets.push(valveFacet.toFacet());
    facets.push(mountBoltedFace.toFacet());
    facets.push(BlueprintFacet("machinekit.vacuum-spec", [
      "cupCount" => Number(params.cupCount, ""),
      "cupDiameterMm" => Number(round3(cupDiaMm), Length.DIMENSION),
      "vacuumKpa" => Number(round3(vacuumKpaVal), Pressure.DIMENSION),
      "hasYawAxis" => Boolean(params.hasYawAxis),
      "effectiveAreaMm2" => Number(round3(effectiveArea.toMm2()), Area.DIMENSION),
      "holdingForceN" => Number(round3(holdingForceVal.toN()), Force.DIMENSION),
      "safePayloadKg" => Number(round3(safePayloadMass.toKg()), Mass.DIMENSION),
      "manifoldWidth" => Number(manifoldW, Length.DIMENSION),
      "manifoldDepth" => Number(manifoldD, Length.DIMENSION),
      "overallHeight" => Number(overallHeight, Length.DIMENSION)
    ]));
    facets.push(BlueprintFacet("machinekit.purchasing", [
      "policy" => Text("make-assembly"),
      "category" => Text("end-effector"),
      "manufacturer" => Text("MachineKit Pneumatics"),
      "partNumber" => Text(sku),
      "sku" => Text(sku),
      "cupCount" => Number(params.cupCount, ""),
      "valveCount" => Number(1.0, ""),
      "mass" => Number(round3(estMass.toKg()), Mass.DIMENSION)
    ]));
    facets.push(BlueprintFacet("materialkit.material", [
      "id" => Text("aluminum-6061"),
      "manifold" => Text("aluminum-6061"),
      "cups" => Text("nbr-rubber")
    ]));

    final findings:Array<ComponentDiagnostic> = [];
    final lowVac = lowVacuumFinding(vacuum);
    if (lowVac != null) findings.push(lowVac);
    final oversized = oversizedArrayFinding(params.cupCount, cupDia);
    if (oversized != null) findings.push(oversized);

    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }

  static function lowVacuumFinding(vacuum:Pressure):Null<ComponentDiagnostic> {
    if (vacuum >= LOW_VACUUM_THRESHOLD) return null;
    return ComponentDiagnostic("vacuum-head.vacuum.low", "vacuumKpa",
      'Operating vacuum ${vacuum.toKpa()} kPa is below 30 kPa; verify holding force margin', Warning);
  }

  static function oversizedArrayFinding(cupCount:Int, cupDiameter:Length):Null<ComponentDiagnostic> {
    if (cupCount <= 6 || cupDiameter <= Length.mm(45.0)) return null;
    return ComponentDiagnostic("vacuum-head.manifold.oversized", "cupDiameterMm",
      '$cupCount cups at ${cupDiameter.toMm()} mm diameter produce a large manifold; verify wrist moment capacity',
      Warning);
  }

  static function partNumber(params:VacuumHeadParams):String {
    final yawCode = params.hasYawAxis ? "YAW" : "FIX";
    return 'MK-VAC-${params.cupCount}X${Math.round(params.cupDiameterMm.toMm())}-${Math.round(params.vacuumKpa.toKpa())}KPA-$yawCode';
  }

  static function box(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature {
    return BlueprintFeature(id, "box", [
      "x" => Number(round3(x), Length.DIMENSION),
      "y" => Number(round3(y), Length.DIMENSION),
      "z" => Number(round3(z), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION)
    ]);
  }

  static function cylinderZ(id:String, ox:Float, oy:Float, fromZ:Float, toZ:Float,
      diameter:Float):BlueprintFeature {
    return BlueprintFeature(id, "cylinder", [
      "diameter" => Number(round3(diameter), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "from" => Number(round3(fromZ), Length.DIMENSION),
      "to" => Number(round3(toZ), Length.DIMENSION)
    ]);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return value.roundTo(3);
}
